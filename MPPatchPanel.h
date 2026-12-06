#import <Cocoa/Cocoa.h>
#import "MPPatchResult.h"

// Call from applicationShouldTerminate: on the main thread. Returns YES while an operation is
// running and replies to the pending termination once the last operation has finished.
BOOL MPPatchDeferTerminationUntilIdle(void);

@interface NSWindow (MPPatchPanel)
- (void)runPatchWithPanel:(NSPanel *)panel progress:(NSProgressIndicator *)progress
                   status:(NSTextField *)status message:(NSString *)message
                   output:(NSString *)output successTitle:(NSString *)successTitle
                     work:(MPPatchResult *(^)(void))work;
@end
