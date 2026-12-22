// No installed input source, keyboard events or system pasteboard writes.
#import "InputBridge.h"
#import <mach/mach_time.h>

@interface MovingEditor : NSObject
@property NSUInteger probes, commits, switchAt, end;
@property(copy) NSString *echo, *initial, *replacement;
@property BOOL reject, redirected, compared, switchOnSecondRange;
@property NSUInteger lateChange, observedUnits, expandAt;
@property NSUInteger selectionLength;
@end
@implementation MovingEditor
- (NSString *)bundleIdentifier {
    return self.probes >= self.switchAt || (self.compared && self.lateChange == 3) ? @"other" : @"editor";
}
- (NSRange)selectedRange {
    self.probes++;
    if (!self.commits && self.compared && self.lateChange == 1) return NSMakeRange(1, 0);
    return NSMakeRange(self.commits ? self.end : 0, self.commits ? 0 : self.selectionLength);
}
- (NSRange)markedRange {
    return self.compared && self.lateChange == 2 ? NSMakeRange(0, 1) : NSMakeRange(NSNotFound, 0);
}
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    if (!self.commits) {
        self.observedUnits += range.length;
        self.compared = self.probes >= 2;
    }
    NSString *unit = self.redirected && self.probes >= 2 ? @"B" : @"A";
    // Trigger between two complete samples independently of metadata probes.
    BOOL changed = self.switchOnSecondRange ? self.probes >= 2 :
        !self.commits && self.observedUnits - range.length >= MIN(8, self.selectionLength);
    NSString *selection = changed ? self.replacement : self.initial;
    NSString *value = self.echo ?: selection ?: [@"" stringByPaddingToLength:self.selectionLength
                                                   withString:unit startingAtIndex:0];
    if (NSMaxRange(range) > value.length) return nil;
    NSString *reply = [value substringWithRange:range];
    if (!self.commits && self.expandAt && self.observedUnits == self.expandAt)
        reply = [@"p" stringByAppendingString:reply];
    return [[NSAttributedString alloc] initWithString:reply];
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    self.commits++;
    if (!self.reject) self.echo = text;
}
@end

// Simulate an editor that expands a one-unit request to a full grapheme.
// Count preflight reads separately from the mandatory acknowledgement.
@interface BoundaryEditor : NSObject
@property(copy) NSString *left, *right, *inserted;
@property NSUInteger reads, commits, echoes, throwAt;
@property BOOL pairOnly;
@end

@implementation BoundaryEditor
- (NSString *)bundleIdentifier { return @"editor"; }
- (NSRange)selectedRange { return NSMakeRange(self.left.length + self.inserted.length, 0); }
- (NSRange)markedRange { return NSMakeRange(NSNotFound, 0); }
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    if (self.inserted) {
        self.echoes++;
        if (!NSEqualRanges(range, NSMakeRange(self.left.length, self.inserted.length))) return nil;
        return [[NSAttributedString alloc] initWithString:self.inserted];
    }
    self.reads++;
    if (self.reads == self.throwAt) [NSException raise:NSRangeException format:@"past end"];
    if (self.pairOnly && range.location == self.left.length && range.length == 1) return nil;
    NSString *value = range.location < self.left.length ? self.left : self.right;
    return [[NSAttributedString alloc] initWithString:value];
}
- (void)insertText:(NSString *)text replacementRange:(NSRange)range {
    self.commits++;
    self.inserted = text;
}
@end

static int checkBoundaries(void) {
    // Independent oracle by input class. Compare exact code units, including
    // canonically equivalent spellings, and bound reads by the old strategy.
    NSArray *gaps = @[@"", @" ", @"\n", @"\u00a0"];
    NSArray *words = @[@"word", @"é", @"e\u0301", @"🇨🇦", @"字", @"VE"];
    NSArray *starts = [words arrayByAddingObjectsFromArray:@[@"hello-", @"@"]];
    NSArray *ends = [words arrayByAddingObjectsFromArray:@[@".", @"!ok"]];
    NSArray *phrases = [starts arrayByAddingObjectsFromArray:@[@".", @"!ok", @"-", @"'", @" ", @"\n"]];
    NSArray *lefts = [gaps arrayByAddingObjectsFromArray:@[@"(", @"@", @"-", @"’", @"A", @"🌱"]];
    NSArray *rights = [gaps arrayByAddingObjectsFromArray:@[@")", @".", @"-", @"B", @"🌱"]];
    NSUInteger cases = 0, reads = 0, prior = 0;
    for (NSString *left in lefts)
        for (NSString *right in rights)
            for (NSString *phrase in phrases) @autoreleasepool {
                BoundaryEditor *editor = [BoundaryEditor new];
                editor.left = left;
                editor.right = right;
                BOOL gap = [gaps containsObject:left];
                BOOL prefix = [@[@"A", @"🌱", @"’"] containsObject:left] && [starts containsObject:phrase]
                    && !([left isEqualToString:@"’"] && [phrase isEqualToString:@"VE"]);
                BOOL suffix = gap && [@[@"B", @"🌱"] containsObject:right] && [ends containsObject:phrase];
                NSString *expected = [NSString stringWithFormat:@"%@%@%@", prefix ? @" " : @"",
                                      phrase, suffix ? @" " : @""];
                YapDelivery result = YapInsert(editor, @"editor", phrase, ^BOOL { return YES; });
                BOOL trailingSpace = [phrase isEqualToString:@" "] || [phrase isEqualToString:@"\n"];
                NSUInteger budget = (left.length > 0) + (gap && !trailingSpace ? (right.length ? 1 : 2) : 0);
                if (result != YapDeliverySent || editor.commits != 1 || editor.echoes != 1 ||
                    editor.reads > budget || ![editor.inserted isEqualToString:expected]) {
                    NSLog(@"Boundary case %lu failed", (unsigned long)cases);
                    return 1;
                }
                reads += editor.reads;
                prior += budget;
                cases++;
            }
    printf("%lu boundary cases, %lu preflight reads vs %lu prior model\n",
           (unsigned long)cases, (unsigned long)reads, (unsigned long)prior);
    return reads >= prior;
}

// Selection probes may service callbacks. Same-length replacements can
// share a prefix, or the editor can move after its last text reply.
static int checkSelectionChanges(void) {
    NSUInteger cases = 0, failed = 0, moved = 0, early = 0, missed = 0;
    for (int submit = 0; submit <= 1; submit++) {
        for (NSUInteger n = 1; n <= 64; n++) @autoreleasepool {
            NSString *original = [@"" stringByPaddingToLength:n withString:@"q" startingAtIndex:0];
            for (NSUInteger i = 0; i <= n; i++) {
                if (i >= 4 && i + 4 < n) continue; // unsampled middle of a long selection
                MovingEditor *editor = [MovingEditor new];
                editor.switchAt = NSUIntegerMax;
                editor.selectionLength = n;
                editor.initial = original;
                editor.replacement = i == n ? original :
                    [original stringByReplacingCharactersInRange:NSMakeRange(i, 1) withString:@"x"];
                editor.end = 4;
                YapDelivery result = (submit ? YapInsertForReturn : YapInsert)(
                    editor, @"editor", @"word", ^BOOL { return YES; });
                if (editor.commits != (i == n) || editor.observedUnits > 16 ||
                    result != (i == n ? YapDeliverySent : YapDeliveryBlocked)) failed++;
                cases++;
                // Retain the earlier second-range schedule. A change before the
                // first tail read is indistinguishable from an initially different tail.
                if (n > 8 && i >= n - 4 && i < n) {
                    MovingEditor *other = [MovingEditor new];
                    other.switchAt = NSUIntegerMax;
                    other.switchOnSecondRange = YES;
                    other.selectionLength = n;
                    other.initial = original;
                    other.replacement = editor.replacement;
                    other.end = 4;
                    YapDelivery prior = (submit ? YapInsertForReturn : YapInsert)(
                        other, @"editor", @"word", ^BOOL { return YES; });
                    if (other.observedUnits > 16 || other.commits > 1 ||
                        prior != (other.commits ? YapDeliverySent : YapDeliveryBlocked)) failed++;
                    missed += other.commits;
                    early++;
                }
            }
        }
        for (NSUInteger kind = 1; kind <= 3; kind++) {
            MovingEditor *editor = [MovingEditor new];
            editor.switchAt = NSUIntegerMax;
            editor.selectionLength = editor.end = 4;
            editor.lateChange = kind;
            YapDelivery result = (submit ? YapInsertForReturn : YapInsert)(
                editor, @"editor", @"word", ^BOOL { return YES; });
            if (!editor.compared || editor.commits ||
                result != (kind == 2 ? YapDeliveryComposing : YapDeliveryBlocked)) moved++;
        }
    }
    printf("%lu violations across %lu bounded selection checks, %lu across 6 late moves\n",
           (unsigned long)failed, (unsigned long)cases, (unsigned long)moved);
    printf("%lu/%lu second-range tail changes indistinguishable before initial sample completed\n",
           (unsigned long)missed, (unsigned long)early);
    return failed + moved;
}

// Revoke the ticket after every possible substring reply. Denial must
// stop further reads, including the fallback for a split surrogate pair.
static int checkReadOwnership(void) {
    int failed = 0, cases = 0;
    for (int submit = 0; submit <= 1; ++submit) {
        __typeof__(&YapInsert) insert = submit ? YapInsertForReturn : YapInsert;
        for (NSUInteger limit = 0; limit <= 16; limit += 4) {
            for (int expand = 0; expand <= (limit != 0); ++expand) {
                MovingEditor *editor = [MovingEditor new];
                editor.selectionLength = 11;
                editor.switchAt = NSUIntegerMax;
                editor.expandAt = expand ? limit : 0;
                YapDelivery result = insert(editor, @"editor", @"word", ^BOOL {
                    return expand || editor.observedUnits < limit;
                });
                if (result != YapDeliveryBlocked || editor.observedUnits != limit || editor.commits) failed++;
                cases++;
            }
        }
        for (NSString *left in @[@"", @" "]) {
            NSUInteger count = left.length + 2;
            for (NSUInteger limit = 0; limit <= count + 1; ++limit) {
                BoundaryEditor *editor = [BoundaryEditor new];
                editor.left = left;
                editor.right = @"🌱";
                editor.pairOnly = YES;
                YapDelivery result = insert(editor, @"editor", @"word", ^BOOL { return editor.reads < limit; });
                BOOL accepts = limit > count;
                if (editor.reads != MIN(count, limit) || editor.commits != accepts ||
                    result != (accepts ? YapDeliverySent : YapDeliveryBlocked) ||
                    (accepts && ![editor.inserted isEqualToString:@"word "])) failed++;
                cases++;
            }
        }
        for (NSString *neighbor in @[@"👨‍👩‍👧‍👦", @"👨🏽‍👩‍👧‍👦", @"👨🏾‍👩🏽‍👧‍👦", @"ab"]) {
            for (int before = 0; before <= 1; before++) {
                BoundaryEditor *editor = [BoundaryEditor new];
                editor.left = before ? neighbor : @"";
                editor.right = before ? @"" : neighbor;
                YapDelivery result = insert(editor, @"editor", @"word", ^BOOL { return YES; });
                BOOL valid = neighbor.length >= 11;
                if (editor.reads != 1 || editor.commits != valid ||
                    result != (valid ? YapDeliverySent : YapDeliveryBlocked) ||
                    (valid && ![editor.inserted isEqualToString:before ? @" word" : @"word "])) failed++;
                cases++;
            }
        }
        for (NSUInteger width = 1; width <= 2; width++) {
            for (int revoke = 0; revoke <= 1; revoke++) {
                BoundaryEditor *editor = [BoundaryEditor new];
                editor.left = editor.right = @"";
                editor.throwAt = width;
                YapDelivery result = insert(editor, @"editor", @"word", ^BOOL {
                    return !revoke || editor.reads < width;
                });
                if (editor.reads != width || editor.commits != !revoke ||
                    result != (revoke ? YapDeliveryBlocked : YapDeliverySent) ||
                    (!revoke && ![editor.inserted isEqualToString:@"word"])) failed++;
                cases++;
            }
        }
    }
    printf("%d violations across %d read revocations, expanded ranges and surrogate fallbacks\n", failed, cases);
    return failed;
}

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
                    // Unlike a real editor this tight fixture otherwise never yields
                    // to AppKit. Drain pending text events outside the timed edit.
                    if (i && i % 10 == 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.001, false);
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
        int failures = checkBoundaries() + checkSelectionChanges() + checkReadOwnership();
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
            // Every read boundary, including a switch during echo and the first stable case.
            for (NSUInteger step = 0; step <= 6; step++) {
                for (NSUInteger end = 0; end <= text.length + 1; end++) {
                    for (int submit = 0; submit <= 1; submit++) {
                        MovingEditor *editor = [MovingEditor new];
                        editor.selectionLength = 1;
                        editor.switchAt = step;
                        editor.end = end;
                        YapDelivery outcome = (submit ? YapInsertForReturn : YapInsert)(
                            editor, @"editor", text, ^BOOL { return YES; });
                        // Three reads precede a replacement. Read after writing, then after echo.
                        BOOL shouldSend = step > 3;
                        BOOL confirmed = step > 5 && end == text.length;
                        if (editor.commits != shouldSend || (outcome == YapDeliverySent) != confirmed ||
                            (outcome == YapDeliveryUncertain) != (shouldSend && !confirmed))
                            failures++;
                    }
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
        // An editor in another process can publish the edit after the write returns.
        int late = 0;
        for (NSString *text in @[@"word", @" two words", @"🐶", @"é"]) {
            MovingEditor *editor = [MovingEditor new];
            editor.switchAt = NSUIntegerMax;
            editor.end = 0;
            editor.reject = YES;
            editor.initial = @"";
            YapReceipt *receipt = [YapReceipt new];
            if (YapInsertNoting(editor, @"editor", text, receipt, ^BOOL { return YES; }) != YapDeliveryUncertain) late++;
            if (YapConfirm(editor, @"editor", receipt)) late++;
            NSString *written = receipt.text;
            editor.end = written.length;
            editor.echo = [written stringByReplacingOccurrencesOfString:@" " withString:@"\u00a0"];
            if (!YapConfirm(editor, @"editor", receipt) || YapConfirm(editor, @"other", receipt)) late++;
            editor.echo = [@"" stringByPaddingToLength:written.length withString:@"x" startingAtIndex:0];
            if (YapConfirm(editor, @"editor", receipt)) late++;
            editor.echo = written;
            editor.end = written.length + 1;
            if (YapConfirm(editor, @"editor", receipt) || editor.commits != 1) late++;
        }
        printf("%d violations across 20 late read-only confirmations\n", late);
        failures += late;
        printf("%d violations across identity changes and clipped edits\n", failures);
        return failures != 0;
    }
}
