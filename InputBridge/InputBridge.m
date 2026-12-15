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

// Ask only for the character immediately before an empty selection. Some
// editors cannot supply context. In that case preserve the transcript verbatim.
static NSString *YapSpacedText(id<IMKTextInput> client, NSString *text, NSRange caret) {
    @try {
        if (caret.length || !caret.location || caret.location >= NSNotFound) return text;
        unichar first = [text characterAtIndex:0];
        NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        if ([space characterIsMember:first] ||
            [@".,!?;:%…)]}’”'/-" rangeOfString:[text substringToIndex:1]].location != NSNotFound)
            return text;

        NSRange range = NSMakeRange(caret.location - 1, 1);
        NSString *left = [client attributedSubstringFromRange:range].string;
        if (!left.length) return text;
        unichar last = [left characterAtIndex:left.length - 1];
        if ([space characterIsMember:last] ||
            [@"([{‘“'/-@#$" rangeOfString:[left substringFromIndex:left.length - 1]].location != NSNotFound)
            return text;
        return [@" " stringByAppendingString:text];
    } @catch (NSException *exception) {
        return text;
    }
}

YapDelivery YapInsert(id obj, NSString *target, NSString *text, BOOL (NS_NOESCAPE ^mayCommit)(void)) {
    id<IMKTextInput> client = obj;
    BOOL sent = NO;
    @try {
        if (!client || !text.length || !target.length ||
            ![[client bundleIdentifier] isEqualToString:target]) return YapDeliveryUnavailable;
        NSRange caret = [client selectedRange];
        if (caret.location >= NSNotFound || caret.length >= NSNotFound) return YapDeliveryNoCaret;
        if (YapHasComposition([client markedRange])) return YapDeliveryComposing;
        text = YapSpacedText(client, text, caret);
        // Calls to the remote text client can pump the run loop. Revalidate
        // after probing spacing, at the last point before the one-way insert.
        if (!NSEqualRanges(caret, [client selectedRange])) return YapDeliveryBlocked;
        if (YapHasComposition([client markedRange])) return YapDeliveryComposing;
        if (!mayCommit()) return YapDeliveryBlocked;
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

// Test only. Mirror an IMK client's plain-string response instead of
// attempting to serialize NSTextView's private font/layout attributes.
@interface YapTestEditor : NSObject
@property(nonatomic, strong) NSTextView *view;
@end

@implementation YapTestEditor
- (NSString *)bundleIdentifier { return @"test.editor"; }
- (NSRange)selectedRange { return self.view.selectedRange; }
- (NSRange)markedRange { return self.view.markedRange; }
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    NSString *text = [self.view.string substringWithRange:range];
    return [[NSAttributedString alloc] initWithString:text];
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    [self.view insertText:text replacementRange:range];
}
@end

// Use anonymous in-process ports, never a registered service.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
id YapTestClient(id view) {
    NSConnection *service = [[NSConnection alloc] initWithReceivePort:[NSMachPort port] sendPort:nil];
    YapTestEditor *client = [YapTestEditor new];
    client.view = view;
    service.rootObject = client;
    NSConnection *peer = [[NSConnection alloc] initWithReceivePort:[NSMachPort port] sendPort:service.receivePort];
    peer.replyTimeout = 2;
    peer.requestTimeout = 2;
    return peer.rootProxy;
}
#pragma clang diagnostic pop
