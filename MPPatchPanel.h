#import <Cocoa/Cocoa.h>
#import "MPPatchResult.h"

BOOL MPPatchDeferTerminationUntilIdle(void);

@interface NSWindow (MPPatchPanel)
- (void)runOperation:(NSString *)message output:(NSURL *)output successTitle:(NSString *)title
                work:(MPPatchResult *(^)(void))work completion:(void (^)(void))published;
@end
