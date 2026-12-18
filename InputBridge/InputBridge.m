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

// An editor can decline a range, including just past the end of its text.
// Keep each lookup independent so the other edge can still be used safely.
static unichar YapNeighbor(id<IMKTextInput> client, NSUInteger index, BOOL before) {
    @try {
        NSString *unit = [client attributedSubstringFromRange:NSMakeRange(index, 1)].string;
        // Safari can expand a one-unit request to a whole grapheme (such as
        // a flag). Inspect the edge nearest the caret, without splitting text.
        if (!before && !unit.length) {
            // A request ending halfway through a surrogate pair can be
            // empty. Retry just that pair, never the surrounding sentence.
            unit = [client attributedSubstringFromRange:NSMakeRange(index, 2)].string;
        }
        if (!unit.length) return 0;
        return [unit characterAtIndex:before ? unit.length - 1 : 0];
    } @catch (NSException *exception) {
        return 0;
    }
}

// Distinguish the character before a possible separator from the one after it.
static BOOL YapAllowsSpace(unichar c, BOOL before) {
    if (!c || [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:c]) return NO;
    static NSCharacterSet *open, *close;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        open = [NSCharacterSet characterSetWithCharactersInString:@"([{‘“'/-@#$"];
        close = [NSCharacterSet characterSetWithCharactersInString:@".,!?;:%…)]}’”'/-"];
    });
    return ![(before ? open : close) characterIsMember:c];
}

static NSString *YapSpacedText(id<IMKTextInput> client, NSString *text, NSUInteger index) {
    // Decide from the transcript first. Never ask the remote editor for
    // adjacent text when neither boundary can take a separator.
    BOOL prefix = index && YapAllowsSpace([text characterAtIndex:0], NO);
    BOOL suffix = YapAllowsSpace([text characterAtIndex:text.length - 1], YES);
    if (!prefix && !suffix) return text;
    unichar left = index ? YapNeighbor(client, index - 1, YES) : 0;
    if (!index || [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:left]) {
        return suffix && YapAllowsSpace(YapNeighbor(client, index, NO), NO)
            ? [text stringByAppendingString:@" "] : text;
    }
    if (!prefix || !YapAllowsSpace(left, YES)) return text;
    if (left == 0x2019 && text.length <= 2) {
        // A curly apostrophe can be a contraction or a closing quote.
        static NSSet<NSString *> *endings;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            endings = [NSSet setWithArray:@[@"s", @"t", @"d", @"ll", @"ve", @"m", @"re"]];
        });
        if ([endings containsObject:text.lowercaseString]) return text;
    }
    return [@" " stringByAppendingString:text];
}

BOOL YapIsSafari(NSString *bundleIdentifier) {
    return [bundleIdentifier isEqualToString:@"com.apple.Safari"] ||
           [bundleIdentifier isEqualToString:@"com.apple.SafariTechnologyPreview"];
}

BOOL YapCanReceiveReturn(id obj, NSString *target) {
    id<IMKTextInput> client = obj;
    @try {
        if (!client || !target.length || ![[client bundleIdentifier] isEqualToString:target]) return NO;
        NSRange caret = [client selectedRange];
        return caret.location < NSNotFound && caret.length < NSNotFound &&
               !YapHasComposition([client markedRange]);
    } @catch (NSException *exception) { return NO; }
}

// Keep at most eight UTF-16 units on the stack. Never read outside the
// selection. A long selection can still change in its unsampled middle.
static BOOL YapSelectionSample(id<IMKTextInput> client, NSRange selection, unichar sample[8]) {
    NSUInteger count = selection.length <= 8 ? selection.length : 4;
    NSString *first = [client attributedSubstringFromRange:NSMakeRange(selection.location, count)].string;
    if (first.length < count) return NO;
    [first getCharacters:sample range:NSMakeRange(0, count)];
    if (selection.length <= 8) return YES;
    NSRange end = NSMakeRange(NSMaxRange(selection) - 4, 4);
    NSString *last = [client attributedSubstringFromRange:end].string;
    if (last.length < 4) return NO;
    [last getCharacters:sample + 4 range:NSMakeRange(last.length - 4, 4)];
    return YES;
}

static YapDelivery YapCommit(id obj, NSString *target, NSString *text, BOOL forReturn,
                             BOOL (NS_NOESCAPE ^mayCommit)(void)) {
    id<IMKTextInput> client = obj;
    BOOL sent = NO;
    @try {
        if (!client || !text.length || !target.length) return YapDeliveryUnavailable;
        NSString *identifier = [client bundleIdentifier];
        if (!identifier.length) return YapDeliveryConnecting;
        if (![identifier isEqualToString:target]) return YapDeliveryUnavailable;
        NSRange caret = [client selectedRange];
        if (caret.location >= NSNotFound || caret.length >= NSNotFound - caret.location)
            return YapDeliveryNoCaret;
        if (YapHasComposition([client markedRange])) return YapDeliveryComposing;
        unichar anchor[8], current[8];
        if (caret.length) {
            if (!mayCommit() || !YapSelectionSample(client, caret, anchor)) return YapDeliveryBlocked;
        } else {
            text = YapSpacedText(client, text, caret.location);
        }
        // A remote read can pump the run loop. Check again after comparing
        // selections so moving the caret during the last reply cancels the edit.
        for (int pass = 0; pass < 2; pass++) {
            if (!NSEqualRanges(caret, [client selectedRange])) return YapDeliveryBlocked;
            if (YapHasComposition([client markedRange])) return YapDeliveryComposing;
            if (![[client bundleIdentifier] isEqualToString:target] || !mayCommit())
                return YapDeliveryBlocked;
            if (!caret.length || pass) break;
            if (!YapSelectionSample(client, caret, current) ||
                memcmp(anchor, current, MIN(8, caret.length) * sizeof(unichar))) return YapDeliveryBlocked;
        }
        sent = YES;
        [client insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
        // Any editor can silently reject or clip input. Keep the transcript
        // recoverable on ambiguous acknowledgement. Never send a second edit.
        if (!mayCommit()) return YapDeliveryUncertain;
        NSRange after = [client selectedRange];
        if (after.location >= NSNotFound || after.length ||
            after.location < caret.location || after.location - caret.location != text.length ||
            ![[client bundleIdentifier] isEqualToString:target] || !mayCommit())
            return YapDeliveryUncertain;
        // A rejected replacement can collapse the old selection exactly
        // where the new caret would be. Check only the proposed edit span.
        NSRange inserted = NSMakeRange(caret.location, text.length);
        NSString *echo = [client attributedSubstringFromRange:inserted].string;
        if (![echo isEqualToString:text] || !mayCommit()) return YapDeliveryUncertain;
        if (forReturn) {
            if (YapHasComposition([client markedRange]) ||
                !NSEqualRanges([client selectedRange], after) ||
                ![[client bundleIdentifier] isEqualToString:target] || !mayCommit())
                return YapDeliveryUncertain;
        }
        return YapDeliverySent;
    } @catch (NSException *exception) {
        return sent ? YapDeliveryUncertain : YapDeliveryUnavailable;
    }
}

YapDelivery YapInsert(id obj, NSString *target, NSString *text, BOOL (NS_NOESCAPE ^mayCommit)(void)) {
    return YapCommit(obj, target, text, NO, mayCommit);
}

YapDelivery YapInsertForReturn(id obj, NSString *target, NSString *text, BOOL (NS_NOESCAPE ^mayCommit)(void)) {
    return YapCommit(obj, target, text, YES, mayCommit);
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
    if (NSMaxRange(range) > self.view.string.length) return nil;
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
