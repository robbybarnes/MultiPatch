#import <Cocoa/Cocoa.h>
#import "MPPatchResult.h"

@interface NSWindow (MPPatchPanel)
- (void)runPatchWithPanel:(NSPanel *)panel progress:(NSProgressIndicator *)progress
                   output:(NSString *)output successTitle:(NSString *)successTitle
                     work:(MPPatchResult *(^)(void))work;
@end
