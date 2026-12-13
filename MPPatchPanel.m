#import "MPPatchPanel.h"
#import "MPPatchEngine.h"

// The app has a single document window. Keep AppKit and quit handling on its main thread.
static MPPatchProgress *activeJob;
static BOOL terminationPending;

BOOL MPPatchDeferTerminationUntilIdle(void) {
    if (!activeJob) return NO;
    terminationPending = YES;
    return YES;
}

@implementation NSWindow (MPPatchPanel)
- (void)cancelPatch:(id)sender {
    [activeJob requestCancellation];
}

- (void)runOperation:(NSString *)message output:(NSURL *)output successTitle:(NSString *)title
                work:(MPPatchResult *(^)(void))work completion:(void (^)(void))published {
    if (self.attachedSheet || activeJob) return;
    MPPatchProgress *job = activeJob = [MPPatchProgress job];
    NSPanel *sheet = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 134)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    sheet.releasedWhenClosed = NO;
    NSTextField *status = [NSTextField labelWithString:message];
    status.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    NSProgressIndicator *bar = [NSProgressIndicator new];
    bar.style = NSProgressIndicatorStyleBar;
    bar.indeterminate = YES;
    bar.maxValue = 1;
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelPatch:)];
    cancel.keyEquivalent = @"\e";
    NSView *content = sheet.contentView;
    for (NSView *view in @[status, bar, cancel]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [status.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:24],
        [status.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [bar.leadingAnchor constraintEqualToAnchor:status.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-24],
        [bar.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:14],
        [cancel.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],
        [cancel.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16]
    ]];
    [self beginSheet:sheet completionHandler:nil];
    [bar startAnimation:self];
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *timer) {
        double fraction = job.fractionCompleted;
        cancel.enabled = job.cancellable && !job.cancelled;
        if (fraction > 0) {
            bar.indeterminate = NO;
            bar.doubleValue = fraction;
        }
        if (job.cancelled) status.stringValue = @"Cancelling…";
        else if (terminationPending) status.stringValue = @"Finishing before quitting…";
        else if (fraction > 0) status.stringValue = [NSString stringWithFormat:@"%@  %.0f%%", message, 100 * fraction];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    id<NSObject> activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:message];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            [job becomeCurrentWithPendingUnitCount:0];
            MPPatchResult *result = work();
            [job resignCurrent];
            dispatch_async(dispatch_get_main_queue(), ^{
                [timer invalidate];
                [bar stopAnimation:self];
                [self endSheet:sheet];
                [NSProcessInfo.processInfo endActivity:activity];
                activeJob = nil;
                if (result.published) published();
                if (terminationPending) {
                    terminationPending = NO;
                    BOOL quit = result.status == MPPatchSuccess || result.status == MPPatchCancelled;
                    [NSApp replyToApplicationShouldTerminate:quit];
                    if (quit) return;
                }
                if (result.status == MPPatchCancelled) return;
                NSAlert *alert = [NSAlert new];
                alert.messageText = !result.published ? @"Operation Failed" :
                    result.IsWarning ? @"Completed with a Warning" : title;
                NSMutableArray *lines = [NSMutableArray array];
                if (result.published) [lines addObject:output.lastPathComponent];
                if (result.Message) [lines addObject:result.Message];
                if (result.verification) [lines addObject:result.verification];
                alert.informativeText = [lines componentsJoinedByString:@"\n\n"];
                alert.alertStyle = result.status == MPPatchSuccess ? NSAlertStyleInformational : NSAlertStyleWarning;
                [alert addButtonWithTitle:@"OK"];
                if (result.published) [alert addButtonWithTitle:@"Show in Finder"];
                [alert beginSheetModalForWindow:self completionHandler:^(NSModalResponse response) {
                    if (response == NSAlertSecondButtonReturn)
                        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[output]];
                }];
            });
        }
    });
}
@end
