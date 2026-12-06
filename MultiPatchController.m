//
//  MultiPatchController.m
//  MultiPatcher
//
//  Created by Paul Kratt on 12/1/18.
//

#import "MultiPatchController.h"
#import "MPSettings.h"
#import "MPPatchPanel.h"
#import "MPPatchWindow.h"

@implementation MultiPatchController

-(void)applicationDidFinishLaunching:(NSNotification *)notification{
    //Hard-coded to off at startup, to force the user to realize that the output will probably be invalid.
    //Desired workflow:
    //User tries patching, program notifies them that their input file is wrong.
    //User goes into preferences and disables the check and applies patch again.
    //User gets a file that might work, but might not, since their input was wrong.
    MPSettings.IgnoreChecksum = NO;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

// Closing a main window while Settings is open leaves the app running with no way back to it.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [self.wndApply showIfNoMainWindow];
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    return MPPatchDeferTerminationUntilIdle() ? NSTerminateLater : NSTerminateNow;
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        if (!url.isFileURL) continue;
        NSNumber *isDirectory = nil;
        if ([url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil] && isDirectory.boolValue) {
            continue;
        }
        [self.wndApply openPatchURL:url];
        break;
    }
}

- (IBAction)showPreferences:(id)sender {
    _chkIgnoreChecksum.state = MPSettings.IgnoreChecksum ? NSControlStateValueOn : NSControlStateValueOff;
    [_wndPreferences makeKeyAndOrderFront:self];
}

- (IBAction)chkIgnoreChecksum_Changed:(id)sender {
    MPSettings.IgnoreChecksum = (_chkIgnoreChecksum.state == NSControlStateValueOn);
}
@end
