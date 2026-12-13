#import <Cocoa/Cocoa.h>

@interface MPPatchWindow : NSWindow <NSToolbarDelegate, NSMenuItemValidation>
- (void)openPatchURL:(NSURL *)patch;
- (IBAction)openPatch:(id)sender;
- (IBAction)showPreferences:(id)sender;
- (IBAction)showPatchInfo:(id)sender;
- (IBAction)chooseOutput:(id)sender;
@end
