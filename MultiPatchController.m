#import "MultiPatchController.h"
#import "MPPatchWindow.h"
#import "MPPatchPanel.h"

@implementation MultiPatchController {
    MPPatchWindow *_window;
}

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    _window = [MPPatchWindow new];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [_window makeKeyAndOrderFront:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [_window makeKeyAndOrderFront:nil];
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    return MPPatchDeferTerminationUntilIdle() ? NSTerminateLater : NSTerminateNow;
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        NSNumber *regular = nil;
        if (url.isFileURL && [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] && regular.boolValue) {
            [_window openPatchURL:url];
            break;
        }
    }
}

- (IBAction)openPatch:(id)sender { [_window openPatch:sender]; }
- (IBAction)showPreferences:(id)sender { [_window showPreferences:sender]; }
@end
