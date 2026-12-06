#import <Cocoa/Cocoa.h>
#import "MPPatchResult.h"

@interface NSWindow (MPPatchPanel)
- (void)runPatchWithPanel:(NSPanel *)panel progress:(NSProgressIndicator *)progress
                   status:(NSTextField *)status message:(NSString *)message
                   output:(NSString *)output successTitle:(NSString *)successTitle
                     work:(MPPatchResult *(^)(void))work;
@end
