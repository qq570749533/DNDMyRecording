//
//  DNDRecordingHook.m
//  DNDMyRecording
//

#import "DNDRecordingHook.h"
#import "DNDConstants.h"
#import "DNDNotDisturb.h"
#import "DNDRuntime.h"

static IMP sOriginalSetRecording = NULL;

// 以下状态只在 DNDWorkQueue() 上读写，天然串行，不需要额外加锁
static BOOL sCycleActive = NO;
static BOOL sTookAssertion = NO;
static NSString *sPreviousMode = nil;

#pragma mark - 工作队列

/// 勿扰操作都走这条串行队列：
/// 1) 不阻塞调用 setRecording: 的那条线程（查状态/取断言/撤断言都是同步 XPC）；
/// 2) 串行保证「开录 → 停录」的处理顺序与事件顺序一致；
/// 3) 状态变量由队列串行保护，省掉锁。
static dispatch_queue_t DNDWorkQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.wkk.dndmyrecording.work", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(queue, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

#pragma mark - 录制周期

static void DNDRecordingDidStart(void) {
    // 已在一个周期内就不再抓取，否则录前模式会被当前（default）冲掉
    if (sCycleActive) {
        return;
    }
    sCycleActive = YES;

    NSString *current = [DNDCurrentModeIdentifier() copy];
    sPreviousMode = current;

    // 录屏前已经是勿扰/专注模式：状态本来就对，省掉取断言，停录时也不必撤
    if (current && [current isEqualToString:DNDDefaultModeIdentifier]) {
        sTookAssertion = NO;
        return;
    }
    sTookAssertion = DNDTakeDefaultModeAssertion();
}

static void DNDRecordingDidStop(void) {
    if (!sCycleActive) {
        return;
    }
    sCycleActive = NO;

    if (sTookAssertion && DNDInvalidateAssertions()) {
        sTookAssertion = NO;
    }

    NSString *previous = sPreviousMode;
    sPreviousMode = nil;
    if (previous.length > 0 && ![previous isEqualToString:DNDDefaultModeIdentifier]) {
        DNDActivateMode(previous);
    }
}

static void DNDHandleRecordingChange(BOOL recording) {
    @autoreleasepool {
        @try {
            if (recording) {
                DNDRecordingDidStart();
            } else {
                DNDRecordingDidStop();
            }
        } @catch (NSException *exception) {
            NSLog(@"[DNDMyRecording] %@", exception.reason);
        }
    }
}

#pragma mark - Hook

static void DNDSetRecordingHook(id self, SEL _cmd, BOOL recording) {
    // 先还原系统行为；勿扰的读写全部推到工作队列，录制路径不等 XPC 返回
    if (sOriginalSetRecording) {
        ((void (*)(id, SEL, BOOL))sOriginalSetRecording)(self, _cmd, recording);
    }

    dispatch_async(DNDWorkQueue(), ^{
        DNDHandleRecordingChange(recording);
    });
}

static BOOL DNDInstallHook(void) {
    if (sOriginalSetRecording) {
        return YES;
    }
    Class cls = objc_getClass(DNDRecordingRecorderClass.UTF8String);
    if (!cls) {
        return NO;
    }
    Method method = class_getInstanceMethod(cls, DNDSelSetRecording);
    if (!method) {
        return NO;
    }
    IMP original = method_getImplementation(method);
    method_setImplementation(method, (IMP)DNDSetRecordingHook);
    sOriginalSetRecording = original;
    return YES;
}

#pragma mark - 装载重试

void DNDInstallRecordingHookWhenReady(void) {
    if (sOriginalSetRecording) {
        return;
    }

    if (!DNDInstallHook() && !objc_getClass(DNDRecordingRecorderClass.UTF8String)) {
        // 只把 ReplayKit 框架本身带进来，RPScreenRecorder 由它提供
        if (DNDOpenRecordingFramework()) {
            DNDInstallHook();
        }
    }
    if (sOriginalSetRecording) {
        return;
    }

    static NSUInteger attempt = 0;
    if (attempt >= DNDMaxInstallAttempts) {
        return;
    }
    attempt++;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DNDInstallRetryInterval * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        DNDInstallRecordingHookWhenReady();
    });
}

BOOL DNDRecordingHookInstalled(void) {
    return sOriginalSetRecording != NULL;
}
