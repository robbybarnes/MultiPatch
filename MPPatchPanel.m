#import "MPPatchPanel.h"

// Main thread only. Quitting while a codec runs would skip its cleanup and leave a partial
// staging folder beside the destination.
static NSUInteger activeOperations;
static BOOL terminationPending;
static __weak NSTextField *activeStatusLabel;

BOOL MPPatchDeferTerminationUntilIdle(void) {
    if (activeOperations == 0) return NO;
    terminationPending = YES;
    activeStatusLabel.stringValue = @"Finishing before quitting…";
    return YES;
}

@implementation NSWindow (MPPatchPanel)
- (void)runPatchWithPanel:(NSPanel *)panel progress:(NSProgressIndicator *)progress
                   status:(NSTextField *)status message:(NSString *)message
                   output:(NSString *)output successTitle:(NSString *)successTitle
                     work:(MPPatchResult *(^)(void))work {
    if (self.attachedSheet || panel.sheetParent) return;
    status.stringValue = message;
    activeStatusLabel = status;
    [self beginSheet:panel completionHandler:nil];
    [progress startAnimation:self];
    activeOperations++;
    // Keeps macOS from terminating the app automatically or suddenly while the codec runs.
    id<NSObject> activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:message];

    // Serialize codec runs so only one patch job touches disk/shared UI state at a time.
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("multipatch.operations", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        @autoreleasepool {
            MPPatchResult *result = work();
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSProcessInfo.processInfo endActivity:activity];
                activeOperations--;
                if (activeOperations == 0) activeStatusLabel = nil;
                BOOL published = !result || result.IsWarning;
                if (terminationPending && activeOperations == 0) {
                    terminationPending = NO;
                    if (published) {
                        // The user already chose to quit and the output was published cleanly.
                        [NSApp replyToApplicationShouldTerminate:YES];
                        return;
                    }
                    // Cancel termination so the user sees the failure instead of silent data loss.
                    [NSApp replyToApplicationShouldTerminate:NO];
                }
                [progress stopAnimation:self];
                [self endSheet:panel];
                NSAlert *alert = [[NSAlert alloc] init];
                alert.messageText = !published ? @"Operation failed" :
                                    result.IsWarning ? @"Completed with a warning" : successTitle;
                alert.informativeText = result ? result.Message : output.lastPathComponent;
                alert.alertStyle = published ? NSAlertStyleInformational : NSAlertStyleWarning;
                [alert addButtonWithTitle:@"OK"];
                if (published) [alert addButtonWithTitle:@"Show in Finder"];
                [alert beginSheetModalForWindow:self completionHandler:^(NSModalResponse response) {
                    if (response == NSAlertSecondButtonReturn) {
                        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:output]]];
                    }
                }];
            });
        }
    });
}
@end
