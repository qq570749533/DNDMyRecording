//
//  DNDRuntime.m
//  DNDMyRecording
//

#import "DNDRuntime.h"
#import "DNDConstants.h"

SEL DNDSelServiceForClient = NULL;
SEL DNDSelDetailsForMode = NULL;
SEL DNDSelQueryState = NULL;
SEL DNDSelTakeAssertion = NULL;
SEL DNDSelInvalidateAssertions = NULL;
SEL DNDSelActivateMode = NULL;

SEL DNDSelActiveModeIdentifier = NULL;
SEL DNDSelActiveModeIdentifiers = NULL;
SEL DNDSelActiveModeAssertionMetadata = NULL;
SEL DNDSelModeIdentifiers = NULL;
SEL DNDSelActiveModeConfiguration = NULL;
SEL DNDSelMode = NULL;
SEL DNDSelModeIdentifier = NULL;
SEL DNDSelIdentifier = NULL;
SEL DNDSelFirstObject = NULL;
SEL DNDSelCount = NULL;
SEL DNDSelSetRecording = NULL;

void DNDRuntimePrepare(void) {
    static BOOL prepared = NO;
    if (prepared) {
        return;
    }
    prepared = YES;

    DNDSelServiceForClient = @selector(serviceForClientIdentifier:);
    DNDSelDetailsForMode = @selector(userRequestedAssertionDetailsWithIdentifier:modeIdentifier:lifetime:);
    DNDSelQueryState = @selector(queryCurrentStateWithError:);
    DNDSelTakeAssertion = @selector(takeModeAssertionWithDetails:error:);
    DNDSelInvalidateAssertions = @selector(invalidateAllActiveModeAssertionsWithError:);
    DNDSelActivateMode = @selector(activateModeWithDetails:error:);

    DNDSelActiveModeIdentifier = @selector(activeModeIdentifier);
    DNDSelActiveModeIdentifiers = @selector(activeModeIdentifiers);
    DNDSelActiveModeAssertionMetadata = @selector(activeModeAssertionMetadata);
    DNDSelModeIdentifiers = @selector(modeIdentifiers);
    DNDSelActiveModeConfiguration = @selector(activeModeConfiguration);
    DNDSelMode = @selector(mode);
    DNDSelModeIdentifier = @selector(modeIdentifier);
    DNDSelIdentifier = @selector(identifier);
    DNDSelFirstObject = @selector(firstObject);
    DNDSelCount = @selector(count);
    DNDSelSetRecording = @selector(setRecording:);
}

id DNDSend(id object, SEL selector) {
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

id DNDSendOptional(id object, SEL selector) {
    if (!object || !selector || ![object respondsToSelector:selector]) {
        return nil;
    }
    return DNDSend(object, selector);
}

NSUInteger DNDSendCount(id object) {
    if (!object || ![object respondsToSelector:DNDSelCount]) {
        return 0;
    }
    return ((NSUInteger (*)(id, SEL))objc_msgSend)(object, DNDSelCount);
}

NSString *DNDString(id object) {
    if (![object isKindOfClass:[NSString class]]) {
        return nil;
    }
    NSString *string = (NSString *)object;
    return string.length > 0 ? string : nil;
}

Class DNDClass(NSString *className, Class *cache) {
    if (!className) {
        return Nil;
    }
    Class cls = cache ? *cache : Nil;
    if (cls) {
        return cls;
    }
    cls = objc_getClass(className.UTF8String);
    if (cls && cache) {
        *cache = cls;   // 幂等写入，多线程最坏只是重复解析一次
    }
    return cls;
}

id DNDServiceForClient(NSString *className, Class *cache, NSString *clientIdentifier) {
    Class cls = DNDClass(className, cache);
    if (!cls || clientIdentifier.length == 0) {
        return nil;
    }
    if (![cls respondsToSelector:DNDSelServiceForClient]) {
        return nil;
    }
    return ((id (*)(id, SEL, id))objc_msgSend)((id)cls, DNDSelServiceForClient, clientIdentifier);
}

id DNDService(NSString *className, Class *cache) {
    return DNDServiceForClient(className, cache, DNDClientIdentifier);
}
