#import "MPPatchWindow.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "MPSettings.h"
#import "MPPatchPanel.h"

@implementation MPPatchWindow
static mbFlipWindow* _flipper;

-(void)awakeFromNib{
    [super awakeFromNib];
    _flipper = [mbFlipWindow new];
}

-(void)close{
    [super close];
    [[NSApplication sharedApplication] terminate:nil];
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
    txtRomPath.acceptFileDrop = ^BOOL(NSURL * target) {
        [self setTargetFile:target];
        return YES;
    };
    txtPatchPath.acceptFileDrop = ^BOOL(NSURL * target) {
        [self setPatchFile:target];
        return YES;
    };
}

-(void)orderOut:(id)sender{
    [super orderOut:sender];
    txtRomPath.acceptFileDrop = nil;
    txtPatchPath.acceptFileDrop = nil;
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
    PatchFormat currentFormat = [MPPatchEngine detectPatchAtPath:selfile];
    [btnApply setEnabled:currentFormat != UNKNOWNPAT];
    // Both BPS encoders produce the same on-disk format.
    [lblPatchFormat setStringValue:currentFormat == BPSDELTA ? @"BPS" : [MPPatchEngine nameForFormat:currentFormat]];
}

- (IBAction)btnSelectPatch:(id)sender{
	NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSInteger result) {
        if(result == NSOKButton){
            [self setPatchFile:[[fbox URLs] objectAtIndex:0]];
        }
    }];
}

-(void)setTargetFile:(NSURL*)target{
    NSString* selfile = [target path];
    [txtRomPath setStringValue:selfile];

}

- (IBAction)btnSelectOriginal:(id)sender {
    NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSInteger result) {
        if(result == NSOKButton){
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
    [fbox beginSheetModalForWindow:self completionHandler:^(NSInteger result) {
        if(result == NSOKButton){
            NSString* selfile = [[fbox URL] path];
            [txtOutputPath setStringValue:selfile];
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
