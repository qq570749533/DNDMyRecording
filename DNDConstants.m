//
//  DNDConstants.m
//  DNDMyRecording
//

#import "DNDConstants.h"

NSString *const DNDClientIdentifier = @"com.apple.donotdisturb.control-center.module";
NSString *const DNDAssertionClientIdentifier = @"com.wkk.dndmyrecording";
NSString *const DNDDetailsIdentifier = @"com.wkk.dndmyrecording.recording";
NSString *const DNDFallbackDetailsIdentifier = @"com.apple.control-center.manual-toggle";
NSString *const DNDDefaultModeIdentifier = @"com.apple.donotdisturb.mode.default";
NSString *const DNDRecordingRecorderClass = @"RPScreenRecorder";
NSString *const DNDRecordingFrameworkPath = @"/System/Library/Frameworks/ReplayKit.framework/ReplayKit";

const NSUInteger DNDMaxInstallAttempts = 40;
const NSTimeInterval DNDInstallRetryInterval = 0.5;
