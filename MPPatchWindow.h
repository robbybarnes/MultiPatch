#import <Cocoa/Cocoa.h>
#include "mbFlipWindow.h"
#include "MPFileTextField.h"

#import "MPPatchEngine.h"

@interface MPPatchWindow : NSWindow{
    IBOutlet MPFileTextField *txtPatchPath;
    IBOutlet MPFileTextField *txtRomPath;
	IBOutlet NSTextField *txtOutputPath;
	IBOutlet id lblPatchFormat;
    IBOutlet __weak NSWindow *wndCreator;
	IBOutlet id pnlPatching;
	IBOutlet id	barProgress;
	IBOutlet id btnApply;
	IBOutlet NSTextField *lblStatus;
    PatchFormat currentFormat;
}

- (IBAction)btnApply:(id)sender;
- (IBAction)btnSelectPatch:(id)sender;
- (IBAction)btnSelectOriginal:(id)sender;
- (IBAction)btnSelectOutput:(id)sender;
- (IBAction)btnCreatePatch:(id)sender;
- (void)openPatchURL:(NSURL *)patch;
// Shows the Apply window if neither it nor the Create window is on screen.
- (void)showIfNoMainWindow;
+ (mbFlipWindow*)flipper;

@end
