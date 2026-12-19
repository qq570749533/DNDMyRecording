//
//  DNDConstants.h
//  DNDMyRecording
//
//  插件用到的固定字符串与装载参数，集中一处，方便和上游行为对照。
//

#import <Foundation/Foundation.h>

/// DND 私有服务客户端标识（与上游一致，伪装成控制中心勿扰模块）
FOUNDATION_EXPORT NSString *const DNDClientIdentifier;

/// 断言标识（与上游一致）
FOUNDATION_EXPORT NSString *const DNDDetailsIdentifier;

/// 系统默认勿扰模式的 mode identifier
FOUNDATION_EXPORT NSString *const DNDDefaultModeIdentifier;

/// 感知录屏状态的类
FOUNDATION_EXPORT NSString *const DNDRecordingRecorderClass;

/// 装载 RPScreenRecorder 的框架路径
FOUNDATION_EXPORT NSString *const DNDRecordingFrameworkPath;

/// hook 安装的重试上限与间隔（与上游一致：40 × 0.5s）
FOUNDATION_EXPORT const NSUInteger DNDMaxInstallAttempts;
FOUNDATION_EXPORT const NSTimeInterval DNDInstallRetryInterval;
