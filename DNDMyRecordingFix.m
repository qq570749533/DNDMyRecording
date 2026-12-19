// DNDMyRecordingFix.m
// 录屏时自动开勿扰；停止后撤销勿扰并切回录屏前的专注模式。
//
// 行为依据：上游 1.3.3 二进制逐指令还原
//   目标进程 com.apple.springboard；hook -[RPScreenRecorder setRecording:]
//   开录：按 activeModeIdentifier → activeModeIdentifiers.firstObject →
//         activeModeAssertionMetadata → activeModeConfiguration.mode 取当前模式并保存，
//         再对 com.apple.donotdisturb.mode.default 取断言
//   停录：撤销本插件取过的断言；录前模式非空且非 default 时重新激活
//   DND 客户端标识 com.apple.donotdisturb.control-center.module
//   断言标识 com.apple.control-center.manual-toggle
//
// 相比上游的差异（只减风险、不改行为）
//   1. 不 load ControlCenter 的 ReplayKitModule.bundle，改为 dlopen ReplayKit.framework，
//      只取 RPScreenRecorder，不把 CC 模块塞进 SpringBoard。
//   2. 类与 SEL 全部缓存，热路径不再做 objc_getClass / 字符串→SEL 解析。
//   3. service / class / method 一律判空，hook 主体与初始化各包 @try，异常不进 safe mode。
//   4. 开录信号重复触发时不再覆盖已保存的录前模式（上游会把「工作」等模式冲成 default，
//      导致停录后切不回去）。
//   5. 单切片 arm64e + 构建时 ldid 重签，并带 .roothidepatch 软链。

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

static NSString *const kCCClientIdentifier = @"com.apple.donotdisturb.control-center.module";
static NSString *const kDetailsIdentifier = @"com.apple.control-center.manual-toggle";
static NSString *const kDefaultModeIdentifier = @"com.apple.donotdisturb.mode.default";

static const NSUInteger kMaxInstallAttempts = 40;
static const NSTimeInterval kInstallRetryInterval = 0.5;

// SEL 在 constructor 里一次性取好，热路径直接用
static SEL kSelServiceForClient;
static SEL kSelDetailsForMode;
static SEL kSelQueryState;
static SEL kSelTakeAssertion;
static SEL kSelInvalidateAssertions;
static SEL kSelActivateMode;
static SEL kSelActiveModeIdentifier;
static SEL kSelActiveModeIdentifiers;
static SEL kSelActiveModeAssertionMetadata;
static SEL kSelModeIdentifiers;
static SEL kSelActiveModeConfiguration;
static SEL kSelMode;
static SEL kSelModeIdentifier;
static SEL kSelIdentifier;
static SEL kSelFirstObject;
static SEL kSelCount;
static SEL kSelSetRecording;

static void SNPrepareSelectors(void) {
	kSelServiceForClient = @selector(serviceForClientIdentifier:);
	kSelDetailsForMode = @selector(userRequestedAssertionDetailsWithIdentifier:modeIdentifier:lifetime:);
	kSelQueryState = @selector(queryCurrentStateWithError:);
	kSelTakeAssertion = @selector(takeModeAssertionWithDetails:error:);
	kSelInvalidateAssertions = @selector(invalidateAllActiveModeAssertionsWithError:);
	kSelActivateMode = @selector(activateModeWithDetails:error:);
	kSelActiveModeIdentifier = @selector(activeModeIdentifier);
	kSelActiveModeIdentifiers = @selector(activeModeIdentifiers);
	kSelActiveModeAssertionMetadata = @selector(activeModeAssertionMetadata);
	kSelModeIdentifiers = @selector(modeIdentifiers);
	kSelActiveModeConfiguration = @selector(activeModeConfiguration);
	kSelMode = @selector(mode);
	kSelModeIdentifier = @selector(modeIdentifier);
	kSelIdentifier = @selector(identifier);
	kSelFirstObject = @selector(firstObject);
	kSelCount = @selector(count);
	kSelSetRecording = @selector(setRecording:);
}

static IMP gOriginalSetRecording = NULL;
static BOOL gCycleActive = NO;
static BOOL gTookAssertion = NO;
static NSString *gPreviousMode = nil;

// 类缓存：只缓存解析成功的，未加载的类下次还会再试
static Class gClassStateService = Nil;
static Class gClassAssertionService = Nil;
static Class gClassSelectionService = Nil;
static Class gClassAssertionDetails = Nil;

#pragma mark - 基础调用

static inline id SNMsg(id object, SEL selector) {
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static inline id SNMsgOptional(id object, SEL selector) {
    if (!object || ![object respondsToSelector:selector]) {
        return nil;
    }
    return SNMsg(object, selector);
}

static inline NSUInteger SNCount(id object) {
    if (!object || ![object respondsToSelector:kSelCount]) {
        return 0;
    }
    return ((NSUInteger (*)(id, SEL))objc_msgSend)(object, kSelCount);
}

static NSString *SNString(id object) {
    if (![object isKindOfClass:[NSString class]]) {
        return nil;
    }
    return [(NSString *)object length] > 0 ? (NSString *)object : nil;
}

static Class SNClass(const char *name, Class *cache) {
    Class cls = *cache;
    if (!cls) {
        cls = objc_getClass(name);
        if (cls) {
            *cache = cls;   // 幂等写入，多线程下最坏只是重复解析一次
        }
    }
    return cls;
}

#pragma mark - DND 服务

static id SNService(const char *className, Class *cache) {
    Class cls = SNClass(className, cache);
    if (!cls) {
        return nil;
    }
    return ((id (*)(id, SEL, id))objc_msgSend)((id)cls, kSelServiceForClient, kCCClientIdentifier);
}

static id SNDetailsForMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return nil;
    }
    Class cls = SNClass("DNDModeAssertionDetails", &gClassAssertionDetails);
    if (!cls) {
        return nil;
    }
    return ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)cls,
                                                      kSelDetailsForMode,
                                                      kDetailsIdentifier,
                                                      modeIdentifier,
                                                      nil);
}

// 单个 mode / configuration 对象 → mode identifier
static NSString *SNModeFromModeObject(id object) {
    NSString *value = SNString(SNMsgOptional(object, kSelModeIdentifier));
    if (value) {
        return value;
    }
    return SNString(SNMsgOptional(object, kSelIdentifier));
}

// NSArray / NSSet / 单个对象 → 第一个可用 mode identifier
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

// 沿上游顺序取当前生效的专注模式
static NSString *SNModeFromState(id state) {
    NSString *mode = SNString(SNMsgOptional(state, kSelActiveModeIdentifier));
    if (mode) {
        return mode;
    }

    id identifiers = SNMsgOptional(state, kSelActiveModeIdentifiers);
    if (SNCount(identifiers) > 0) {
        mode = SNModeFromContainer(SNMsgOptional(identifiers, kSelFirstObject));
        if (mode) {
            return mode;
        }
    }

    id metadata = SNMsgOptional(state, kSelActiveModeAssertionMetadata);
    if (metadata) {
        mode = SNModeFromContainer(SNMsgOptional(metadata, kSelModeIdentifiers));
        if (!mode) {
            mode = SNModeFromContainer(metadata);
        }
        if (mode) {
            return mode;
        }
    }

    id configuration = SNMsgOptional(state, kSelActiveModeConfiguration);
    if (configuration) {
        mode = SNModeFromModeObject(SNMsgOptional(configuration, kSelMode));
        if (mode) {
            return mode;
        }
    }

    return nil;
}

static NSString *SNCurrentMode(void) {
    id service = SNService("DNDStateService", &gClassStateService);
    if (!service) {
        return nil;
    }
    NSError *error = nil;
    id state = ((id (*)(id, SEL, NSError **))objc_msgSend)(service, kSelQueryState, &error);
    return SNModeFromState(state);
}

static void SNTakeDefaultAssertion(void) {
    id service = SNService("DNDModeAssertionService", &gClassAssertionService);
    id details = SNDetailsForMode(kDefaultModeIdentifier);
    if (!service || !details) {
        return;
    }
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service, kSelTakeAssertion, details, NULL);
    gTookAssertion = YES;
}

static void SNInvalidateAssertions(void) {
    id service = SNService("DNDModeAssertionService", &gClassAssertionService);
    if (service) {
        ((void (*)(id, SEL, NSError **))objc_msgSend)(service, kSelInvalidateAssertions, NULL);
    }
    gTookAssertion = NO;
}

static void SNActivateMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return;
    }
    id service = SNService("DNDModeSelectionService", &gClassSelectionService);
    id details = SNDetailsForMode(modeIdentifier);
    if (!service || !details) {
        return;
    }
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service, kSelActivateMode, details, NULL);
}

#pragma mark - 录制周期

static void SNRecordingDidStart(void) {
    // 已在一个录制周期内就不再重复抓取，否则录前模式会被当前（default）冲掉
    if (gCycleActive) {
        return;
    }
    gCycleActive = YES;
    gPreviousMode = [SNCurrentMode() copy];
    SNTakeDefaultAssertion();
}

static void SNRecordingDidStop(void) {
    if (!gCycleActive) {
        return;
    }
    gCycleActive = NO;

    if (gTookAssertion) {
        SNInvalidateAssertions();
    }

    NSString *previous = gPreviousMode;
    gPreviousMode = nil;
    if (previous.length > 0 && ![previous isEqualToString:kDefaultModeIdentifier]) {
        SNActivateMode(previous);
    }
}

#pragma mark - Hook

static void SNSetRecordingHook(id self, SEL _cmd, BOOL recording) {
    if (gOriginalSetRecording) {
        ((void (*)(id, SEL, BOOL))gOriginalSetRecording)(self, _cmd, recording);
    }

    @autoreleasepool {
        @try {
            if (recording) {
                SNRecordingDidStart();
            } else {
                SNRecordingDidStop();
            }
        } @catch (NSException *exception) {
            NSLog(@"[DNDMyRecording] %@", exception.reason);
        }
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
    Method method = class_getInstanceMethod(cls, kSelSetRecording);
    if (!method) {
        return;
    }
    IMP original = method_getImplementation(method);
    method_setImplementation(method, (IMP)SNSetRecordingHook);
    gOriginalSetRecording = original;
}

#pragma mark - 装载

static void SNTryInstall(NSUInteger attempt) {
    if (gOriginalSetRecording) {
        return;
    }

    if (!objc_getClass("RPScreenRecorder")) {
        static void *replayKit = NULL;
        if (!replayKit) {
            replayKit = dlopen("/System/Library/Frameworks/ReplayKit.framework/ReplayKit",
                               RTLD_LAZY | RTLD_GLOBAL);
        }
    }

    SNInstallHook();
    if (gOriginalSetRecording || attempt >= kMaxInstallAttempts) {
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kInstallRetryInterval * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SNTryInstall(attempt + 1);
    });
}

__attribute__((constructor)) static void SNInitialize(void) {
    SNPrepareSelectors();
    dispatch_async(dispatch_get_main_queue(), ^{
        SNTryInstall(0);
    });
}
