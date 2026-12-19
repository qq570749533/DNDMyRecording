// DNDMyRecordingFix.m
// 录屏时自动开勿扰；停止后撤销勿扰并切回录屏前的专注模式。
//
// 行为按上游 1.3.3 二进制逐指令还原：
//   - 目标进程：com.apple.springboard
//   - hook：-[RPScreenRecorder setRecording:]
//   - 开录：读当前 DND 状态里的 mode identifier 存起来，再对
//           com.apple.donotdisturb.mode.default 取一条断言
//   - 停录：撤销本插件取过的断言；若录前模式非空且不是 default，重新激活它
//   - DND 私有服务客户端标识：com.apple.donotdisturb.control-center.module
//
// 与上游的差异（只减风险，不改行为）：
//   1. 不再 load ControlCenter 的 ReplayKitModule.bundle，改成 dlopen
//      ReplayKit.framework —— 只需 RPScreenRecorder 这个类，不把 CC 模块
//      塞进 SpringBoard。
//   2. 所有 DND 调用与 hook 主体包 @try，service/class/method 一律判空。
//   3. 编译期关闭 chained fixups，产出经典 bind 表，rootful/rootless/roothide
//      通吃，不需要 .roothidepatch。
//   4. 单切片 arm64e + 构建时 ldid 重签，杜绝签名失效。

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *const kCCClientIdentifier = @"com.apple.donotdisturb.control-center.module";
static NSString *const kDetailsIdentifier = @"com.apple.control-center.manual-toggle";
static NSString *const kDefaultModeIdentifier = @"com.apple.donotdisturb.mode.default";

static IMP gOriginalSetRecording = NULL;
static BOOL gTookAssertion = NO;
static NSString *gPreviousMode = nil;

#pragma mark - 小工具

static NSString *SNString(id object) {
    if (![object isKindOfClass:[NSString class]]) {
        return nil;
    }
    return [(NSString *)object length] > 0 ? (NSString *)object : nil;
}

static id SNCallObject(id object, NSString *selectorName) {
    if (!object) {
        return nil;
    }
    SEL sel = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:sel]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(object, sel);
}

static NSUInteger SNCount(id object) {
    if ([object respondsToSelector:@selector(count)]) {
        return ((NSUInteger (*)(id, SEL))objc_msgSend)(object, @selector(count));
    }
    return 0;
}

#pragma mark - DND 服务

static id SNService(NSString *className) {
    Class cls = objc_getClass(className.UTF8String);
    if (!cls) {
        return nil;
    }
    return ((id (*)(id, SEL, id))objc_msgSend)((id)cls,
                                              sel_registerName("serviceForClientIdentifier:"),
                                              kCCClientIdentifier);
}

static id SNDetailsForMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return nil;
    }
    Class cls = objc_getClass("DNDModeAssertionDetails");
    if (!cls) {
        return nil;
    }
    return ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)cls,
                                                      sel_registerName("userRequestedAssertionDetailsWithIdentifier:modeIdentifier:lifetime:"),
                                                      kDetailsIdentifier,
                                                      modeIdentifier,
                                                      nil);
}

// 单个 mode / configuration 对象 → mode identifier
static NSString *SNModeFromModeObject(id object) {
    NSString *value = SNString(SNCallObject(object, @"modeIdentifier"));
    if (value) {
        return value;
    }
    return SNString(SNCallObject(object, @"identifier"));
}

// 集合（NSArray / NSSet）或单个对象 → 第一个可用 mode identifier
static NSString *SNModeFromContainer(id object) {
    if (!object) {
        return nil;
    }
    if ([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSSet class]]) {
        for (id item in (id<NSFastEnumeration>)object) {
            NSString *mode = SNModeFromModeObject(item);
            if (mode) {
                return mode;
            }
        }
        return nil;
    }
    return SNModeFromModeObject(object);
}

// 沿上游顺序取当前生效的专注模式：
// activeModeIdentifier → activeModeIdentifiers.firstObject →
// activeModeAssertionMetadata → activeModeConfiguration.mode
static NSString *SNModeFromState(id state) {
    if (!state) {
        return nil;
    }

    NSString *mode = SNString(SNCallObject(state, @"activeModeIdentifier"));
    if (mode) {
        return mode;
    }

    id identifiers = SNCallObject(state, @"activeModeIdentifiers");
    if (SNCount(identifiers) > 0) {
        mode = SNModeFromContainer(SNCallObject(identifiers, @"firstObject"));
        if (mode) {
            return mode;
        }
    }

    id metadata = SNCallObject(state, @"activeModeAssertionMetadata");
    if (metadata) {
        mode = SNModeFromContainer(SNCallObject(metadata, @"modeIdentifiers"));
        if (!mode) {
            mode = SNModeFromContainer(metadata);
        }
        if (mode) {
            return mode;
        }
    }

    id configuration = SNCallObject(state, @"activeModeConfiguration");
    if (configuration) {
        mode = SNModeFromModeObject(SNCallObject(configuration, @"mode"));
        if (mode) {
            return mode;
        }
    }

    return nil;
}

static NSString *SNCurrentMode(void) {
    id service = SNService(@"DNDStateService");
    if (!service) {
        return nil;
    }
    NSError *error = nil;
    id state = ((id (*)(id, SEL, NSError **))objc_msgSend)(service,
                                                          sel_registerName("queryCurrentStateWithError:"),
                                                          &error);
    return SNModeFromState(state);
}

static void SNTakeDefaultAssertion(void) {
    id service = SNService(@"DNDModeAssertionService");
    id details = SNDetailsForMode(kDefaultModeIdentifier);
    if (!service || !details) {
        return;
    }
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service,
                                                      sel_registerName("takeModeAssertionWithDetails:error:"),
                                                      details,
                                                      NULL);
    gTookAssertion = YES;
}

static void SNInvalidateAssertions(void) {
    id service = SNService(@"DNDModeAssertionService");
    if (service) {
        ((void (*)(id, SEL, NSError **))objc_msgSend)(service,
                                                      sel_registerName("invalidateAllActiveModeAssertionsWithError:"),
                                                      NULL);
    }
    gTookAssertion = NO;
}

static void SNActivateMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return;
    }
    id service = SNService(@"DNDModeSelectionService");
    id details = SNDetailsForMode(modeIdentifier);
    if (!service || !details) {
        return;
    }
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service,
                                                      sel_registerName("activateModeWithDetails:error:"),
                                                      details,
                                                      NULL);
}

#pragma mark - Hook

static void SNSetRecordingHook(id self, SEL _cmd, BOOL recording) {
    if (gOriginalSetRecording) {
        ((void (*)(id, SEL, BOOL))gOriginalSetRecording)(self, _cmd, recording);
    }

    @try {
        if (recording) {
            gPreviousMode = [SNCurrentMode() copy];
            SNTakeDefaultAssertion();
        } else {
            if (gTookAssertion) {
                SNInvalidateAssertions();
            }
            if (gPreviousMode.length > 0 && ![gPreviousMode isEqualToString:kDefaultModeIdentifier]) {
                SNActivateMode(gPreviousMode);
            }
        }
    } @catch (NSException *exception) {
        NSLog(@"[DNDMyRecording] %@", exception);
    }
}

static void SNInstallHook(void) {
    if (gOriginalSetRecording) {
        return;
    }
    Class cls = objc_getClass("RPScreenRecorder");
    if (!cls) {
        return;
    }
    Method method = class_getInstanceMethod(cls, sel_registerName("setRecording:"));
    if (!method) {
        return;
    }
    IMP original = method_getImplementation(method);
    method_setImplementation(method, (IMP)SNSetRecordingHook);
    gOriginalSetRecording = original;
}

#pragma mark - 装载：最多轮询 40 次 × 0.5s

static void SNTryInstall(NSUInteger attempt) {
    if (gOriginalSetRecording) {
        return;
    }

    if (!objc_getClass("RPScreenRecorder")) {
        // 只在 SpringBoard 里带起 ReplayKit 框架本身，RPScreenRecorder 由它提供
        static void *replayKit = NULL;
        if (!replayKit) {
            replayKit = dlopen("/System/Library/Frameworks/ReplayKit.framework/ReplayKit",
                               RTLD_LAZY | RTLD_GLOBAL);
        }
    }

    SNInstallHook();
    if (gOriginalSetRecording || attempt >= 40) {
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SNTryInstall(attempt + 1);
    });
}

__attribute__((constructor)) static void SNInitialize(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            SNTryInstall(0);
        } @catch (NSException *exception) {
            NSLog(@"[DNDMyRecording] install failed: %@", exception);
        }
    });
}
