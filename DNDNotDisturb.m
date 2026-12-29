//
//  DNDNotDisturb.m
//  DNDMyRecording
//

#import "DNDNotDisturb.h"
#import "DNDConstants.h"
#import "DNDRuntime.h"

// 类缓存：只缓存解析成功的，未加载的类下次还会再试
static Class sStateServiceClass = Nil;
static Class sAssertionServiceClass = Nil;
static Class sSelectionServiceClass = Nil;
static Class sAssertionDetailsClass = Nil;

#pragma mark - 断言详情

static id DNDDetailsForModeWithIdentifier(NSString *detailsIdentifier, NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return nil;
    }
    Class cls = DNDClass(@"DNDModeAssertionDetails", &sAssertionDetailsClass);
    if (!cls || ![cls respondsToSelector:DNDSelDetailsForMode]) {
        return nil;
    }
    return ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)cls,
                                                      DNDSelDetailsForMode,
                                                      detailsIdentifier,
                                                      modeIdentifier,
                                                      nil);
}

static id DNDDetailsForMode(NSString *modeIdentifier) {
    return DNDDetailsForModeWithIdentifier(DNDDetailsIdentifier, modeIdentifier);
}

#pragma mark - 模式解析

// 单个 mode / configuration 对象 → mode identifier
static NSString *DNDModeFromObject(id object) {
    NSString *value = DNDString(DNDSendOptional(object, DNDSelModeIdentifier));
    if (value) {
        return value;
    }
    return DNDString(DNDSendOptional(object, DNDSelIdentifier));
}

// NSArray / NSSet / 单个对象 → 第一个可用 mode identifier
static NSString *DNDModeFromContainer(id object) {
    if (!object) {
        return nil;
    }
    if ([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSSet class]]) {
        for (id item in (id<NSFastEnumeration>)object) {
            NSString *mode = DNDModeFromObject(item);
            if (mode) {
                return mode;
            }
        }
        return nil;
    }
    return DNDModeFromObject(object);
}

// 上游顺序：activeModeIdentifier → activeModeIdentifiers.firstObject →
//          activeModeAssertionMetadata → activeModeConfiguration.mode
static NSString *DNDModeFromState(id state) {
    NSString *mode = DNDString(DNDSendOptional(state, DNDSelActiveModeIdentifier));
    if (mode) {
        return mode;
    }

    id identifiers = DNDSendOptional(state, DNDSelActiveModeIdentifiers);
    if (DNDSendCount(identifiers) > 0) {
        mode = DNDModeFromContainer(DNDSendOptional(identifiers, DNDSelFirstObject));
        if (mode) {
            return mode;
        }
    }

    id metadata = DNDSendOptional(state, DNDSelActiveModeAssertionMetadata);
    if (metadata) {
        mode = DNDModeFromContainer(DNDSendOptional(metadata, DNDSelModeIdentifiers));
        if (!mode) {
            mode = DNDModeFromContainer(metadata);
        }
        if (mode) {
            return mode;
        }
    }

    id configuration = DNDSendOptional(state, DNDSelActiveModeConfiguration);
    if (configuration) {
        mode = DNDModeFromObject(DNDSendOptional(configuration, DNDSelMode));
        if (mode) {
            return mode;
        }
    }

    return nil;
}

#pragma mark - 对外接口

NSString *DNDCurrentModeIdentifier(void) {
    id service = DNDService(@"DNDStateService", &sStateServiceClass);
    if (!service) {
        return nil;
    }
    if (![service respondsToSelector:DNDSelQueryState]) {
        return nil;
    }
    NSError *error = nil;
    id state = ((id (*)(id, SEL, NSError **))objc_msgSend)(service, DNDSelQueryState, &error);
    if (error) {
        return nil;
    }
    return DNDModeFromState(state);
}

// 记录本周期实际取到断言的 client（位掩码），停录只撤这些 client 的断言
static NSUInteger sAssertionClientsTaken = 0;
enum { DNDClientOwn = 1 << 0, DNDClientFallback = 1 << 1 };

// 0=被拒/出错 1=已发出但回查未确认生效 2=回查确认已切到默认勿扰
static int DNDTakeAssertionForClient(NSString *clientIdentifier, NSString *detailsIdentifier) {
    id service = DNDServiceForClient(@"DNDModeAssertionService", &sAssertionServiceClass,
                                     clientIdentifier);
    id details = DNDDetailsForModeWithIdentifier(detailsIdentifier, DNDDefaultModeIdentifier);
    if (!service || !details || ![service respondsToSelector:DNDSelTakeAssertion]) {
        return 0;
    }
    NSError *error = nil;
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service, DNDSelTakeAssertion, details, &error);
    if (error) {
        return 0;
    }
    // 取断言可能被服务静默拒绝（自有 client 不在允许名单时 1.3.9 真机失效）：
    // 回查当前模式确实切到默认勿扰才算成功，否则让上层回退
    NSString *current = DNDCurrentModeIdentifier();
    return (current && [current isEqualToString:DNDDefaultModeIdentifier]) ? 2 : 1;
}

BOOL DNDTakeDefaultModeAssertion(void) {
    // 先自有 client：停录 invalidate 只撤自己这条，不碰用户手动勿扰
    int own = DNDTakeAssertionForClient(DNDAssertionClientIdentifier, DNDDetailsIdentifier);
    if (own > 0) {
        // 无论回查是否确认都记账：断言可能已生效只是状态传播慢，停录必须撤掉
        sAssertionClientsTaken |= DNDClientOwn;
        if (own == 2) {
            return YES;
        }
    }
    // 自有 client 被拒/未生效：回退上游已验证的 CC client + manual-toggle 标识。
    // 录前已是默认勿扰时上层根本不取断言，用户手动勿扰仍不受影响；
    // 仅录屏期间手动开勿扰这一边缘情况会随停录一并撤掉（与 1.3.8 行为一致）
    int fallback = DNDTakeAssertionForClient(DNDClientIdentifier, DNDFallbackDetailsIdentifier);
    if (fallback > 0) {
        sAssertionClientsTaken |= DNDClientFallback;
        return YES;
    }
    // 回退也被拒但自有断言已发出：仍算已取，停录时撤自有那条
    return own > 0;
}

static BOOL DNDInvalidateForClient(NSString *clientIdentifier) {
    id service = DNDServiceForClient(@"DNDModeAssertionService", &sAssertionServiceClass,
                                     clientIdentifier);
    if (!service || ![service respondsToSelector:DNDSelInvalidateAssertions]) {
        return NO;
    }
    NSError *error = nil;
    ((void (*)(id, SEL, NSError **))objc_msgSend)(service, DNDSelInvalidateAssertions, &error);
    return error == nil;
}

BOOL DNDInvalidateAssertions(void) {
    BOOL ok = YES;
    if (sAssertionClientsTaken & DNDClientOwn) {
        if (DNDInvalidateForClient(DNDAssertionClientIdentifier)) {
            sAssertionClientsTaken &= ~DNDClientOwn;
        } else {
            ok = NO;
        }
    }
    if (sAssertionClientsTaken & DNDClientFallback) {
        if (DNDInvalidateForClient(DNDClientIdentifier)) {
            sAssertionClientsTaken &= ~DNDClientFallback;
        } else {
            ok = NO;
        }
    }
    return ok;
}

BOOL DNDActivateMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return NO;
    }
    id service = DNDService(@"DNDModeSelectionService", &sSelectionServiceClass);
    id details = DNDDetailsForMode(modeIdentifier);
    if (!service || !details || ![service respondsToSelector:DNDSelActivateMode]) {
        return NO;
    }
    NSError *error = nil;
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service, DNDSelActivateMode, details, &error);
    return error == nil;
}
