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

static id DNDDetailsForMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return nil;
    }
    Class cls = DNDClass(@"DNDModeAssertionDetails", &sAssertionDetailsClass);
    if (!cls) {
        return nil;
    }
    return ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)cls,
                                                      DNDSelDetailsForMode,
                                                      DNDDetailsIdentifier,
                                                      modeIdentifier,
                                                      nil);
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
    NSError *error = nil;
    id state = ((id (*)(id, SEL, NSError **))objc_msgSend)(service, DNDSelQueryState, &error);
    return DNDModeFromState(state);
}

BOOL DNDTakeDefaultModeAssertion(void) {
    id service = DNDService(@"DNDModeAssertionService", &sAssertionServiceClass);
    id details = DNDDetailsForMode(DNDDefaultModeIdentifier);
    if (!service || !details) {
        return NO;
    }
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service, DNDSelTakeAssertion, details, NULL);
    return YES;
}

BOOL DNDInvalidateAssertions(void) {
    id service = DNDService(@"DNDModeAssertionService", &sAssertionServiceClass);
    if (!service) {
        return NO;
    }
    ((void (*)(id, SEL, NSError **))objc_msgSend)(service, DNDSelInvalidateAssertions, NULL);
    return YES;
}

BOOL DNDActivateMode(NSString *modeIdentifier) {
    if (modeIdentifier.length == 0) {
        return NO;
    }
    id service = DNDService(@"DNDModeSelectionService", &sSelectionServiceClass);
    id details = DNDDetailsForMode(modeIdentifier);
    if (!service || !details) {
        return NO;
    }
    ((void (*)(id, SEL, id, NSError **))objc_msgSend)(service, DNDSelActivateMode, details, NULL);
    return YES;
}
