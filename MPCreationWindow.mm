//
//  CreationController.mm
//  MultiPatch
//

#import "MPCreationWindow.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "MPPatchPanel.h"

@implementation MPCreationWindow

-(void)makeKeyAndOrderFront:(id)sender{
    [super makeKeyAndOrderFront:sender];
    __weak typeof(self) weakSelf = self;
    txtOrigFile.acceptFileDrop = ^BOOL(NSURL * target) {
        [weakSelf setOriginalFile:target];
        return YES;
    };
    txtModFile.acceptFileDrop = ^BOOL(NSURL * target) {
        [weakSelf setModifiedFile:target];
        return YES;
    };
}

-(void)orderOut:(id)sender{
    [super orderOut:sender]; //This is what you do when you order a pizza
    txtOrigFile.acceptFileDrop = nil;
    txtModFile.acceptFileDrop = nil;
}

-(void)updateCreateButton{
    BOOL ready = currentFormat != UNKNOWNPAT &&
                 txtOrigFile.stringValue.length > 0 &&
                 txtModFile.stringValue.length > 0 &&
                 txtPatchFile.stringValue.length > 0;
    [btnCreatePatch setEnabled:ready];
}

-(void)setOriginalFile:(NSURL*)original{
    NSString* selfile = [original path];
    [txtOrigFile setStringValue:selfile];
    [self updateCreateButton];
}

- (IBAction)btnPickOrig:(id)sender {
    NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
        if(result == NSModalResponseOK){
            [self setOriginalFile:[[fbox URLs] objectAtIndex:0]];
        }
    }];
}

-(void)setModifiedFile:(NSURL*)modified{
    NSString* selfile = [modified path];
    [txtModFile setStringValue:selfile];
    [self updateCreateButton];
}

- (IBAction)btnPickModified:(id)sender{
    NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
        if(result == NSModalResponseOK){
            [self setModifiedFile:[[fbox URLs] objectAtIndex:0]];
        }
    }];
}

- (IBAction)btnPickOutput:(id)sender{
    NSSavePanel *fbox = [NSSavePanel savePanel];
    outputPanel = fbox;
	[fbox setExtensionHidden:NO];
    [ddFormats removeAllItems];
    for (NSNumber *number in [MPPatchEngine creationFormats]) {
        PatchFormat format = (PatchFormat)number.integerValue;
        NSString *title = [NSString stringWithFormat:@"%@ (*.%@)", [MPPatchEngine nameForFormat:format],
                           [MPPatchEngine extensionsForFormat:format].firstObject];
        [ddFormats addItemWithTitle:title];
        ddFormats.lastItem.tag = format;
    }
    if (currentFormat != UNKNOWNPAT) [ddFormats selectItemWithTag:currentFormat];
    ddFormats.target = self;
    ddFormats.action = @selector(outputFormatChanged:);
    [fbox setAccessoryView:vwFormatPicker];
    [self outputFormatChanged:ddFormats];
    if (txtPatchFile.stringValue.length) {
        fbox.directoryURL = [NSURL fileURLWithPath:txtPatchFile.stringValue.stringByDeletingLastPathComponent isDirectory:YES];
        fbox.nameFieldStringValue = txtPatchFile.stringValue.lastPathComponent;
    } else {
        NSString *basis = txtModFile.stringValue.length ? txtModFile.stringValue : txtOrigFile.stringValue;
        if (basis.length) {
            NSString *ext = [MPPatchEngine extensionsForFormat:(PatchFormat)ddFormats.selectedTag].firstObject;
            NSString *stem = basis.lastPathComponent.stringByDeletingPathExtension;
            fbox.directoryURL = [NSURL fileURLWithPath:basis.stringByDeletingLastPathComponent isDirectory:YES];
            fbox.nameFieldStringValue = ext.length ? [stem stringByAppendingPathExtension:ext] : stem;
        }
    }
    [fbox beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK) {
            self->currentFormat = (PatchFormat)self->ddFormats.selectedTag;
            [self->txtPatchFile setStringValue:fbox.URL.path];
            [self->lblPatchFormat setStringValue:[MPPatchEngine nameForFormat:self->currentFormat]];
            [self updateCreateButton];
        }
        self->outputPanel = nil;
    }];
}

- (void)outputFormatChanged:(id)sender {
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (NSString *extension in [MPPatchEngine extensionsForFormat:(PatchFormat)ddFormats.selectedTag]) {
        UTType *type = [UTType typeWithFilenameExtension:extension];
        if (type && ![types containsObject:type]) [types addObject:type];
    }
    outputPanel.allowedContentTypes = types;
}

- (IBAction)btnCreatePatch:(id)sender{
    NSString *original = txtOrigFile.stringValue;
    NSString *modified = txtModFile.stringValue;
    NSString *output = txtPatchFile.stringValue;
    PatchFormat format = currentFormat;
    [self runPatchWithPanel:pnlPatching progress:barProgress status:lblStatus message:@"Creating patch…"
                     output:output successTitle:@"Patch created" work:^{
        return [MPPatchEngine createPatch:format original:original modified:modified output:output];
    }];
}

- (IBAction)btnApplyMode:(id)sender {
    mbFlipWindow* flipper = [MPPatchWindow flipper];
    flipper.flipRight = NO;
    [flipper flip:self to:wndApplyPatch];
}

@end
