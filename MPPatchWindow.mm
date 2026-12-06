#import "MPPatchWindow.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "MPSettings.h"
#import "MPPatchPanel.h"

@implementation MPPatchWindow
static mbFlipWindow* _flipper;

-(void)awakeFromNib{
    [super awakeFromNib];
    _flipper = [mbFlipWindow new];
    currentFormat = UNKNOWNPAT;
}

-(void)makeKeyAndOrderFront:(id)sender{
    [super makeKeyAndOrderFront:sender]; //This one gets called when mbFlipWindow flips back to this window
    [self onOrderFront];
}

-(void)orderFront:(id)sender{
    [super orderFront:sender]; //This one gets called when the app starts
    [self onOrderFront];
}

-(void)onOrderFront{
    __weak typeof(self) weakSelf = self;
    txtRomPath.acceptFileDrop = ^BOOL(NSURL * target) {
        [weakSelf setTargetFile:target];
        return YES;
    };
    txtPatchPath.acceptFileDrop = ^BOOL(NSURL * target) {
        [weakSelf setPatchFile:target];
        return YES;
    };
}

-(void)orderOut:(id)sender{
    [super orderOut:sender];
    txtRomPath.acceptFileDrop = nil;
    txtPatchPath.acceptFileDrop = nil;
}

-(void)updateApplyButton{
    BOOL ready = currentFormat != UNKNOWNPAT &&
                 txtPatchPath.stringValue.length > 0 &&
                 txtRomPath.stringValue.length > 0 &&
                 txtOutputPath.stringValue.length > 0;
    [btnApply setEnabled:ready];
}

- (void)showIfNoMainWindow {
    if (self.isVisible || wndCreator.isVisible || _flipper.isFlipping) return;
    [self makeKeyAndOrderFront:nil];
}

- (void)openPatchURL:(NSURL *)patch {
    // A patch job or a window flip is in progress. Switching windows now would leave both showing.
    if (self.attachedSheet || wndCreator.attachedSheet || _flipper.isFlipping) {
        NSBeep();
        return;
    }
    if (wndCreator.isVisible) {
        [wndCreator orderOut:nil];
    }
    [self setPatchFile:patch];
    [self makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (IBAction)btnApply:(id)sender {
    NSString *patch = txtPatchPath.stringValue;
    NSString *source = txtRomPath.stringValue;
    NSString *output = txtOutputPath.stringValue;
    BOOL ignore = MPSettings.IgnoreChecksum;
    [self runPatchWithPanel:pnlPatching progress:barProgress status:lblStatus message:@"Applying patch…"
                     output:output successTitle:@"File patched" work:^{
        return [MPPatchEngine applyPatch:patch toFile:source output:output ignoreChecksum:ignore];
    }];
}

-(void)setPatchFile:(NSURL*)patch{
    NSString* selfile = [patch path];
    [txtPatchPath setStringValue:selfile];
    currentFormat = [MPPatchEngine detectPatchAtPath:selfile];
    // Both BPS encoders produce the same on-disk format.
    [lblPatchFormat setStringValue:currentFormat == BPSDELTA ? @"BPS" : [MPPatchEngine nameForFormat:currentFormat]];
    [self updateApplyButton];
}

- (IBAction)btnSelectPatch:(id)sender{
	NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
        if(result == NSModalResponseOK){
            [self setPatchFile:[[fbox URLs] objectAtIndex:0]];
        }
    }];
}

-(void)setTargetFile:(NSURL*)target{
    NSString* selfile = [target path];
    [txtRomPath setStringValue:selfile];
    [self updateApplyButton];
}

- (IBAction)btnSelectOriginal:(id)sender {
    NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
        if(result == NSModalResponseOK){
            [self setTargetFile:[[fbox URLs] objectAtIndex:0]];
        }
    }];
}

- (IBAction)btnSelectOutput:(id)sender{
	NSSavePanel *fbox = [NSSavePanel savePanel];
    NSString *source = txtRomPath.stringValue;
    if (source.length) {
        NSString *name = source.lastPathComponent;
        NSString *suggestion = [name.stringByDeletingPathExtension stringByAppendingString:@" (patched)"];
        if (name.pathExtension.length) {
            suggestion = [suggestion stringByAppendingPathExtension:name.pathExtension];
            UTType *type = [UTType typeWithFilenameExtension:name.pathExtension];
            if (type) fbox.allowedContentTypes = @[type];
            fbox.allowsOtherFileTypes = YES;
        }
        fbox.nameFieldStringValue = suggestion;
        fbox.directoryURL = [NSURL fileURLWithPath:source.stringByDeletingLastPathComponent isDirectory:YES];
    }
    [fbox beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
        if(result == NSModalResponseOK){
            NSString* selfile = [[fbox URL] path];
            [self->txtOutputPath setStringValue:selfile];
            [self updateApplyButton];
        }
    }];
}

- (IBAction)btnCreatePatch:(id)sender {
    _flipper.flipRight = YES;
    [_flipper flip:self to:wndCreator];
}

+ (mbFlipWindow*)flipper{
    return _flipper;
}

@end
