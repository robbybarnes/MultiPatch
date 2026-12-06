//
//  MultiPatchController.m
//  MultiPatcher
//
//  Created by Paul Kratt on 12/1/18.
//

#import "MultiPatchController.h"
#import "MPSettings.h"
#import "MPPatchPanel.h"

@implementation MultiPatchController

-(void)applicationDidFinishLaunching:(NSNotification *)notification{
    //Hard-coded to off at startup, to force the user to realize that the output will probably be invalid.
    //Desired workflow:
    //User tries patching, program notifies them that their input file is wrong.
    //User goes into preferences and disables the check and applies patch again.
    //User gets a file that might work, but might not, since their input was wrong.
    MPSettings.IgnoreChecksum = NO;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    return MPPatchDeferTerminationUntilIdle() ? NSTerminateLater : NSTerminateNow;
}

- (IBAction)showPreferences:(id)sender {
    _chkIgnoreChecksum.state = MPSettings.IgnoreChecksum ? NSOnState : NSOffState;
    [_wndPreferences makeKeyAndOrderFront:self];
}

- (IBAction)chkIgnoreChecksum_Changed:(id)sender {
    MPSettings.IgnoreChecksum = (_chkIgnoreChecksum.state==NSOnState);
}
@end
