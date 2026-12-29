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
        dispatch_set_target_queue(queue, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

#pragma mark - 录制周期

static void DNDRecordingDidStart(void) {
    // 已在一个周期内就不再抓取，否则录前模式会被当前（default）冲掉
    if (sCycleActive) {
        return;
    }
    NSString *current = [DNDCurrentModeIdentifier() copy];

    // 录屏前已经是默认勿扰（多半用户手动开的）：不取断言，停录时也不撤，用户状态原样保留
    if (current && [current isEqualToString:DNDDefaultModeIdentifier]) {
        sPreviousMode = current;
        sTookAssertion = NO;
        sCycleActive = YES;
        return;
    }
    // 上一周期撤断言失败残留的自有断言还在：直接复用，不重复取
    BOOL took = sTookAssertion || DNDTakeDefaultModeAssertion();
    sPreviousMode = current;
    sTookAssertion = took;
    sCycleActive = YES;
}

static void DNDRecordingDidStop(void) {
    if (!sCycleActive) {
        return;
    }
    BOOL invalidated = YES;
    if (sTookAssertion) {
        invalidated = DNDInvalidateAssertions();
        if (invalidated) {
            sTookAssertion = NO;
        }
        // 撤失败保留 sTookAssertion，下一周期复用/再撤，不假装已恢复
    }
    sCycleActive = NO;

    NSString *previous = sPreviousMode;
    sPreviousMode = nil;
    // 只有自有断言确实撤掉后才恢复录前专注模式；录前无模式/默认勿扰则不做任何恢复，
    // 录屏期间用户手动开的勿扰（CC client）不受影响、停录后保持
    if (invalidated && previous.length > 0 &&
        ![previous isEqualToString:DNDDefaultModeIdentifier]) {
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
        } @catch (__unused NSException *exception) {
            // 吞掉私有调用异常，不逃逸进 hook 生命周期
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
    // 先赋原实现再装 IMP，消除并发线程调 setRecording: 时 orig 为 NULL 的窗口；
    // 方法若继承自超类，用 class_addMethod 只垫到 RPScreenRecorder 本类，不污染超类
    sOriginalSetRecording = original;
    Class superCls = class_getSuperclass(cls);
    Method superMethod = superCls ? class_getInstanceMethod(superCls, DNDSelSetRecording) : NULL;
    if (superMethod && method_getImplementation(superMethod) == original) {
        if (!class_addMethod(cls, DNDSelSetRecording, (IMP)DNDSetRecordingHook,
                             method_getTypeEncoding(method))) {
            sOriginalSetRecording = NULL;
            return NO;
        }
    } else {
        method_setImplementation(method, (IMP)DNDSetRecordingHook);
    }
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
