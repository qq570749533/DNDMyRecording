//
//  DNDRecordingHook.h
//  DNDMyRecording
//
//  录制状态层：把 -[RPScreenRecorder setRecording:] 的开关映射成“录屏周期”，
//  一个周期内只抓一次录前专注模式，停录时恢复。
//  同时负责在 SpringBoard 里等 RPScreenRecorder 出现后装 hook。
//

#import <Foundation/Foundation.h>

/// 立刻尝试装 hook；失败会自己按间隔重试，最多 DNDMaxInstallAttempts 次
FOUNDATION_EXPORT void DNDInstallRecordingHookWhenReady(void);

/// 是否已经装上（调试用）
FOUNDATION_EXPORT BOOL DNDRecordingHookInstalled(void);

/// dlopen ReplayKit.framework（只取 RPScreenRecorder 用），失败返回 NULL
FOUNDATION_EXPORT void *DNDOpenRecordingFramework(void);
