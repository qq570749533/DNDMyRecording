//
//  DNDRuntime.h
//  DNDMyRecording
//
//  运行时基础层：SEL 常量、消息发送、类缓存。
//  只做“怎么调”，不关心“调什么”，供上层 DND 服务与 hook 复用。
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

FOUNDATION_EXPORT void DNDRuntimePrepare(void);

#pragma mark - 选择子（DNDRuntimePrepare 之后可用）

FOUNDATION_EXPORT SEL DNDSelServiceForClient;      // serviceForClientIdentifier:
FOUNDATION_EXPORT SEL DNDSelDetailsForMode;        // userRequestedAssertionDetailsWithIdentifier:modeIdentifier:lifetime:
FOUNDATION_EXPORT SEL DNDSelQueryState;            // queryCurrentStateWithError:
FOUNDATION_EXPORT SEL DNDSelTakeAssertion;         // takeModeAssertionWithDetails:error:
FOUNDATION_EXPORT SEL DNDSelInvalidateAssertions;  // invalidateAllActiveModeAssertionsWithError:
FOUNDATION_EXPORT SEL DNDSelActivateMode;          // activateModeWithDetails:error:

FOUNDATION_EXPORT SEL DNDSelActiveModeIdentifier;
FOUNDATION_EXPORT SEL DNDSelActiveModeIdentifiers;
FOUNDATION_EXPORT SEL DNDSelActiveModeAssertionMetadata;
FOUNDATION_EXPORT SEL DNDSelModeIdentifiers;
FOUNDATION_EXPORT SEL DNDSelActiveModeConfiguration;
FOUNDATION_EXPORT SEL DNDSelMode;
FOUNDATION_EXPORT SEL DNDSelModeIdentifier;
FOUNDATION_EXPORT SEL DNDSelIdentifier;
FOUNDATION_EXPORT SEL DNDSelFirstObject;
FOUNDATION_EXPORT SEL DNDSelCount;
FOUNDATION_EXPORT SEL DNDSelSetRecording;

#pragma mark - 消息发送

/// 直接发送，调用方自己保证对象与选择子有效
FOUNDATION_EXPORT id DNDSend(id object, SEL selector);

/// 先 respondsToSelector: 再发送，缺失或对象为空都返回 nil
FOUNDATION_EXPORT id DNDSendOptional(id object, SEL selector);

/// 取 count，非集合对象返回 0
FOUNDATION_EXPORT NSUInteger DNDSendCount(id object);

/// 只接受非空 NSString，其余一律 nil
FOUNDATION_EXPORT NSString *DNDString(id object);

/// 解析类并缓存；解析失败不缓存，下次还会再试
FOUNDATION_EXPORT Class DNDClass(NSString *className, Class *cache);

/// 取 DND 私有服务实例（serviceForClientIdentifier:，默认客户端标识）
FOUNDATION_EXPORT id DNDService(NSString *className, Class *cache);

/// 同上，指定客户端标识（断言服务用自有标识）
FOUNDATION_EXPORT id DNDServiceForClient(NSString *className, Class *cache, NSString *clientIdentifier);
