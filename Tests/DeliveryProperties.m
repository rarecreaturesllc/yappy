// No installed input source, keyboard events or system pasteboard writes.
#import "InputBridge.h"
#import <mach/mach_time.h>

@interface MovingEditor : NSObject
@property NSUInteger probes, commits, switchAt, end;
@property(copy) NSString *echo, *initial, *replacement;
@property BOOL reject, redirected;
@property NSUInteger selectionLength;
@end
@implementation MovingEditor
- (NSString *)bundleIdentifier { return self.probes >= self.switchAt ? @"other" : @"editor"; }
- (NSRange)selectedRange {
    self.probes++;
    return NSMakeRange(self.commits ? self.end : 0, self.commits ? 0 : self.selectionLength);
}
- (NSRange)markedRange { return NSMakeRange(NSNotFound, 0); }
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    NSString *unit = self.redirected && self.probes >= 2 ? @"B" : @"A";
    NSString *selection = self.probes >= 2 ? self.replacement : self.initial;
    NSString *value = self.echo ?: selection ?: [@"" stringByPaddingToLength:self.selectionLength
                                                   withString:unit startingAtIndex:0];
    if (NSMaxRange(range) > value.length) return nil;
    return [[NSAttributedString alloc] initWithString:[value substringWithRange:range]];
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    self.commits++;
    if (!self.reject) self.echo = text;
}
@end

static int compare(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSInteger clipboard = NSPasteboard.generalPasteboard.changeCount;
        NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 500, 200)];
        id proxy = YapTestClient(view);
        NSArray *parts = @[@"", @"🇨🇦", @"🧑🏽‍💻", @"e\u0301", @"\n", @"字", @"abc", @"…", @" ", @"مرحباً"];
        uint64_t times[parts.count * parts.count * parts.count];
        int i = 0;
        for (NSString *left in parts)
            for (NSString *right in parts)
                for (NSString *word in parts) @autoreleasepool {
                    NSString *phrase = [word stringByAppendingFormat:@"-%d", i];
                    view.string = [NSString stringWithFormat:@"%@delete%@", left, right];
                    view.selectedRange = NSMakeRange(left.length, 6);
                    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                    YapDelivery result = YapInsert(proxy, @"test.editor", phrase, ^BOOL { return YES; });
                    times[i++] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
                    NSString *expected = [NSString stringWithFormat:@"%@%@%@", left, phrase, right];
                    if (result != YapDeliverySent || ![view.string isEqualToString:expected]) {
                        NSLog(@"Replacement failed at %d status %ld", i, (long)result);
                        return 1;
                    }
                }
        qsort(times, i, sizeof(*times), compare);
        printf("%d native proxy replacements, median %.1f µs p95 %.1f µs\n",
               i, times[i / 2 - 1] / 1000., times[i * 95 / 100 - 1] / 1000.);
        if (clipboard != NSPasteboard.generalPasteboard.changeCount) return 2;
        int failures = 0;
        for (NSString *part in parts) {
            NSString *text = [part stringByAppendingString:@"!"];
            for (int submit = 0; submit <= 1; submit++) {
                for (int mode = 0; mode < 3; mode++) {
                    MovingEditor *editor = [MovingEditor new];
                    editor.switchAt = NSUIntegerMax;
                    editor.selectionLength = editor.end = text.length;
                    editor.reject = mode == 0;
                    editor.redirected = mode == 1;
                    YapDelivery outcome = (submit ? YapInsertForReturn : YapInsert)(
                        editor, @"editor", text, ^BOOL { return YES; });
                    YapDelivery expected = editor.reject ? YapDeliveryUncertain :
                        editor.redirected ? YapDeliveryBlocked : YapDeliverySent;
                    if (outcome != expected || editor.commits != !editor.redirected) failures++;
                }
            }
            for (NSUInteger step = 0; step <= 4; step++) {
                for (NSUInteger end = 0; end <= text.length + 1; end++) {
                    MovingEditor *editor = [MovingEditor new];
                    editor.selectionLength = 1;
                    editor.switchAt = step;
                    editor.end = end;
                    YapDelivery outcome = YapInsert(editor, @"editor", text, ^BOOL { return YES; });
                    BOOL shouldSend = step > 2;
                    BOOL confirmed = step > 3 && end == text.length;
                    if (editor.commits != shouldSend || (outcome == YapDeliverySent) != confirmed ||
                        (outcome == YapDeliveryUncertain) != (shouldSend && !confirmed))
                        failures++;
                }
            }
        }
        int changed = 0;
        for (NSArray *pair in @[@[@"😀", @"😁"], @[@"ab", @"ac"], @[@"e\u0301", @"e\u0300"],
                               @[@"🇩🇪", @"🇫🇷"], @[@"🧑🏽", @"👩🏽"]]) {
            for (int submit = 0; submit <= 1; submit++) {
                for (int redirect = 0; redirect <= 1; redirect++) {
                    MovingEditor *editor = [MovingEditor new];
                    editor.switchAt = NSUIntegerMax;
                    editor.initial = pair[0];
                    editor.replacement = pair[redirect];
                    editor.selectionLength = editor.initial.length;
                    editor.end = 4;
                    YapDelivery outcome = (submit ? YapInsertForReturn : YapInsert)(
                        editor, @"editor", @"word", ^BOOL { return YES; });
                    if (editor.commits != !redirect ||
                        outcome != (redirect ? YapDeliveryBlocked : YapDeliverySent)) changed++;
                }
            }
        }
        printf("%d violations across 20 shared-prefix selection checks\n", changed);
        failures += changed;
        printf("%d violations across identity changes and clipped edits\n", failures);
        return failures != 0;
    }
}
