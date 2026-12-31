#import "Caught.h"
NSError *caught(void (NS_NOESCAPE ^block)(void)) {
    @try { block(); return nil; }
    @catch (NSException *e) {
        return [NSError errorWithDomain:@"Speechfield" code:2 userInfo:@{NSLocalizedDescriptionKey: e.reason ?: e.name}];
    }
}
