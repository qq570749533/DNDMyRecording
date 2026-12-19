//
//  DNDRecordingHook.m
//  DNDMyRecording
//

#import "DNDRecordingHook.h"
#import "DNDConstants.h"
#import "DNDNotDisturb.h"
#import "DNDRuntime.h"

static IMP sOriginalSetRecording = NULL;
static BOOL sCycleActive = NO;
static BOOL sTookAssertion = NO;
static NSString *sPreviousMode = nil;

#pragma mark - 录制周期

static void DNDRecordingDidStart(void) {
    // 已在一个周期内就不再抓取，否则录前模式会被当前（default）冲掉
    if (sCycleActive) {
        return;
    }
    sCycleActive = YES;

    sPreviousMode = [DNDCurrentModeIdentifier() copy];
    if (DNDTakeDefaultModeAssertion()) {
        sTookAssertion = YES;
    }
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

#pragma mark - Hook

static void DNDSetRecordingHook(id self, SEL _cmd, BOOL recording) {
    if (sOriginalSetRecording) {
        ((void (*)(id, SEL, BOOL))sOriginalSetRecording)(self, _cmd, recording);
    }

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

    static NSUInteger attempt = 0;
    if (sOriginalSetRecording || attempt >= DNDMaxInstallAttempts) {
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
