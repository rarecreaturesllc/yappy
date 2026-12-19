// Use a private, offscreen WebKit view. Only the synthetic document is
// accessible to this adapter. No global shortcuts or input sources are used.
#import "InputBridge.h"
#import <WebKit/WebKit.h>

static void runLoop(void) {
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                           beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.004]];
}

// An offscreen view has no system IMK connection. For this integration test
// the page supplies its selection and adjacent characters. Native insertion
// itself goes through the WebKit first responder and the real input bridge.
@interface BrowserClient : NSObject
@property(nonatomic, strong) WKWebView *webView;
@property(nonatomic, strong) id<NSObject, NSTextInputClient> editor;
@property(nonatomic) NSUInteger commits;
@end

@implementation BrowserClient
- (id)read:(NSString *)expression {
    __block id value;
    __block BOOL finished = NO;
    [self.webView evaluateJavaScript:expression
                   completionHandler:^(id result, NSError *error) {
                       if (error) {
                           NSLog(@"Fixture failed: %@", error.localizedDescription);
                           exit(2);
                       }
                       value = result;
                       finished = YES;
                   }];
    NSTimeInterval limit = NSProcessInfo.processInfo.systemUptime + 5;
    while (!finished && NSProcessInfo.processInfo.systemUptime < limit)
        runLoop();
    if (!finished) {
        NSLog(@"Timed out waiting for browser test");
        exit(3);
    }
    return value;
}
- (NSString *)bundleIdentifier {
    return @"com.apple.Safari";
}
- (NSRange)selectedRange {
    NSArray *offsets = [self read:@"readCaret()"];
    NSUInteger start = [offsets[0] unsignedIntegerValue];
    return NSMakeRange(start, [offsets[1] unsignedIntegerValue] - start);
}
- (NSRange)markedRange {
    return NSMakeRange(NSNotFound, 0);
}
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
    NSString *script =
        [NSString stringWithFormat:@"value().slice(%lu,%lu)", (unsigned long)range.location,
                                   (unsigned long)NSMaxRange(range)];
    NSString *text = [self read:script];
    return [text isKindOfClass:NSString.class] ? [[NSAttributedString alloc] initWithString:text]
                                               : nil;
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    self.commits++;
    [self.editor insertText:text replacementRange:range];
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 720, 640)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        BrowserClient *client = [BrowserClient new];
        client.webView = [[WKWebView alloc] initWithFrame:window.contentView.bounds
                                            configuration:configuration];
        [window.contentView addSubview:client.webView];
        NSString *html = [NSString stringWithContentsOfFile:@"Tests/Browser.html"
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
        if (!html.length)
            return 2;
        [client.webView loadHTMLString:html baseURL:nil];
        NSTimeInterval limit = NSProcessInfo.processInfo.systemUptime + 10;
        while (client.webView.loading || client.webView.estimatedProgress < 1) {
            if (NSProcessInfo.processInfo.systemUptime >= limit)
                return 3;
            runLoop();
        }
        [window makeFirstResponder:client.webView];
        client.editor = (id)window.firstResponder;
        if (![client.editor respondsToSelector:@selector(insertText:replacementRange:)])
            return 4;
        BOOL endurance = argc == 2 && strcmp(argv[1], "--endurance") == 0;
        if (endurance) {
            NSString *extra = [NSString stringWithContentsOfFile:@"Tests/BrowserProperties.js"
                                                        encoding:NSUTF8StringEncoding error:nil];
            if (!extra.length || [[client read:extra] intValue] < 1000) return 5;
        }
        int count = [[client read:@"cases.length"] intValue];
        if (count < 1) return 5;
        NSMutableArray<NSNumber *> *times = [NSMutableArray array];
        NSUInteger failed = 0, uncertain = 0, writes = 0;
        for (int i = 0; i < count; i++) @autoreleasepool {
            NSDictionary *test = [client read:[NSString stringWithFormat:@"show(%d)", i]];
            YapDelivery expected =
                [test[@"uncertain"] boolValue] ? YapDeliveryUncertain : YapDeliverySent;
            NSUInteger repeats = [test[@"repeat"] unsignedIntegerValue];
            client.commits = 0;
            BOOL matched = YES;
            for (NSUInteger j = 0; j < repeats; j++) {
                double start = NSProcessInfo.processInfo.systemUptime;
                YapDelivery status = YapInsert(client, client.bundleIdentifier, test[@"sample"], ^BOOL { return YES; });
                [times addObject:@((NSProcessInfo.processInfo.systemUptime - start) * 1000)];
                if (status == YapDeliveryUncertain) uncertain++;
                if (status != expected) {
                    if (failed < 8) NSLog(@"Delivery %ld, expected %ld for %@", (long)status, (long)expected, test[@"name"]);
                    matched = NO;
                    break; // never replay an unexpected or ambiguous edit
                }
            }
            writes += client.commits;
            if (!matched || client.commits != repeats || ![[client read:@"readResult().ok"] boolValue]) {
                if (failed < 8) NSLog(@"Unexpected result for %@ (%@)", test[@"name"],
                    [client read:@"JSON.stringify({...readResult(), exact:value()===cases[index].want})"]);
                failed++;
            }
        }
        [times sortUsingSelector:@selector(compare:)];
        if (!times.count) return 5;
        printf("%d offline WebKit controls, %lu calls, %lu writes, %lu uncertain, %lu failed cases, "
               "median %.2f ms p95 %.2f ms\n", count, times.count, writes, uncertain, failed,
               times[(times.count - 1) / 2].doubleValue, times[(times.count * 95 - 1) / 100].doubleValue);
        if (failed || writes != times.count) return 1;
        return 0;
    }
}
