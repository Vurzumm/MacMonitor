// Controlled GUI and helper for LiveHelperTests. Neither process opens an input device.
#import <AppKit/AppKit.h>
#include <unistd.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 1;
        NSString *folder = @(argv[1]);
        BOOL (^requested)(NSString *) = ^BOOL(NSString *name) {
            return [[NSFileManager defaultManager] fileExistsAtPath:[folder stringByAppendingPathComponent:name]];
        };
        if ([[@(argv[0]) lastPathComponent] isEqualToString:@"FixtureHelper"]) {
            for (int i = 0; i < 300 && !requested(@"stop"); ++i) usleep(50000);
            return 0;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(60,100,380,92)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.title = @"MacMonitor test";
        window.releasedWhenClosed = NO;
        NSTextField *label = [NSTextField labelWithString:@"Testing a window closing. No audio is captured."];
        label.frame = NSMakeRect(34,30,325,26);
        [window.contentView addSubview:label];
        if (!requested(@"quit-test")) [window orderFrontRegardless];
        NSTask *helper = [NSTask new];
        NSString *dir = [[NSBundle mainBundle].executablePath stringByDeletingLastPathComponent];
        helper.executableURL = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"FixtureHelper"]];
        helper.arguments = @[folder];
        if (![helper launchAndReturnError:nil]) return 2;
        if (requested(@"quit-test")) {
            [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillTerminateNotification
                object:nil queue:nil usingBlock:^(NSNotification *notification) {
                    [@"done" writeToFile:[folder stringByAppendingPathComponent:@"app-quit"]
                        atomically:YES encoding:NSUTF8StringEncoding error:nil];
                }];
        }
        [[NSString stringWithFormat:@"%d",helper.processIdentifier] writeToFile:[folder stringByAppendingPathComponent:@"ready"]
                    atomically:YES encoding:NSUTF8StringEncoding error:nil];
        if (requested(@"quit-test")) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,12*NSEC_PER_SEC),dispatch_get_main_queue(),^{exit(2);});
            [NSApp run];
            return 0;
        }
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:12];
        while (limit.timeIntervalSinceNow > 0 && !requested(@"quit") && !requested(@"stop")) {
            if (window.isVisible && requested(@"close")) [window close];
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        return 0;
    }
}
