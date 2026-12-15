#import "InputBridge.h"

// IMK clients can be remote Objective-C proxies. A disconnected client can
// raise an exception, including after accepting the insert. Never retry it.
IMKServer *YapStartServer(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    @try {
        NSString *name = [bundle objectForInfoDictionaryKey:@"InputMethodConnectionName"];
        if (!name || !bundle.bundleIdentifier) return nil;
        return [[IMKServer alloc] initWithName:name bundleIdentifier:bundle.bundleIdentifier];
    } @catch (NSException *exception) { return nil; }
}

BOOL YapHasComposition(NSRange marked) {
    // Remote AppKit clients may return {NSNotFound, NSNotFound}.
    return marked.location != NSNotFound && marked.length > 0;
}

BOOL YapIsOwnClient(id obj) {
    @try {
        return [[(id<IMKTextInput>)obj bundleIdentifier] isEqualToString:NSBundle.mainBundle.bundleIdentifier];
    } @catch (NSException *exception) { return YES; }
}

YapDelivery YapInsert(id obj, NSString *target, NSString *text) {
    id<IMKTextInput> client = obj;
    BOOL sent = NO;
    @try {
        if (!client || !text.length || !target.length ||
            ![[client bundleIdentifier] isEqualToString:target] ||
            YapHasComposition([client markedRange])) return YapDeliveryUnavailable;
        sent = YES;
        [client insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
        return YapDeliverySent;
    } @catch (NSException *exception) {
        return sent ? YapDeliveryUncertain : YapDeliveryUnavailable;
    }
}

void YapCheck(void (^block)(void)) {
    @try { block(); }
    @catch (NSException *exception) {
        NSLog(@"Input check failed: %@",exception);
        exit(3);
    }
}

// Test only. Use anonymous in-process ports, never a registered service.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
id YapTestClient(id view) {
    NSConnection *service = [[NSConnection alloc] initWithReceivePort:[NSMachPort port] sendPort:nil];
    service.rootObject = view;
    NSConnection *peer = [[NSConnection alloc] initWithReceivePort:[NSMachPort port] sendPort:service.receivePort];
    peer.replyTimeout = 2;
    peer.requestTimeout = 2;
    return peer.rootProxy;
}
#pragma clang diagnostic pop
