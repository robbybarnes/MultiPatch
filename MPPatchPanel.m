#import "MPPatchPanel.h"

@implementation NSWindow (MPPatchPanel)
- (void)runPatchWithPanel:(NSPanel *)panel progress:(NSProgressIndicator *)progress
                   status:(NSTextField *)status message:(NSString *)message
                   output:(NSString *)output successTitle:(NSString *)successTitle
                     work:(MPPatchResult *(^)(void))work {
    if (self.attachedSheet || panel.sheetParent) return;
    status.stringValue = message;
    [self beginSheet:panel completionHandler:nil];
    [progress startAnimation:self];

    // The legacy PPF codec shares file handles. Run only one codec operation at a time.
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("multipatch.operations", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        @autoreleasepool {
            MPPatchResult *result = work();
            dispatch_async(dispatch_get_main_queue(), ^{
                [progress stopAnimation:self];
                [self endSheet:panel];
                NSAlert *alert = [[NSAlert alloc] init];
                BOOL published = !result || result.IsWarning;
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
