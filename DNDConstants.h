//
//  DNDConstants.h
//  DNDMyRecording
//
//  插件用到的固定字符串与装载参数，集中一处，方便和上游行为对照。
//

#import <Foundation/Foundation.h>

/// 状态查询/模式恢复用的客户端标识（沿用控制中心勿扰模块，只读与恢复）
FOUNDATION_EXPORT NSString *const DNDClientIdentifier;

/// 断言服务专用自有客户端标识：取/撤断言只动自己这条，
/// 不再借用 CC 标识后 invalidateAll 误取消用户手动开启的勿扰
FOUNDATION_EXPORT NSString *const DNDAssertionClientIdentifier;

/// 自有断言标识
FOUNDATION_EXPORT NSString *const DNDDetailsIdentifier;

/// 回退断言标识（与上游一致，控制中心手动开关）：自有 client 被 DND 服务拒绝时用
FOUNDATION_EXPORT NSString *const DNDFallbackDetailsIdentifier;

/// 系统默认勿扰模式的 mode identifier
FOUNDATION_EXPORT NSString *const DNDDefaultModeIdentifier;

/// 感知录屏状态的类
FOUNDATION_EXPORT NSString *const DNDRecordingRecorderClass;

/// 装载 RPScreenRecorder 的框架路径
FOUNDATION_EXPORT NSString *const DNDRecordingFrameworkPath;

/// hook 安装的重试上限与间隔（与上游一致：40 × 0.5s）
FOUNDATION_EXPORT const NSUInteger DNDMaxInstallAttempts;
FOUNDATION_EXPORT const NSTimeInterval DNDInstallRetryInterval;
