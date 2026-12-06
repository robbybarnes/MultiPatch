//
//  CreationController.mm
//  MultiPatch
//

#import "MPCreationWindow.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
@implementation MPCreationWindow

-(void)close{
    [super close];
    [[NSApplication sharedApplication] terminate:nil];
}

-(void)makeKeyAndOrderFront:(id)sender{
    [super makeKeyAndOrderFront:sender];
    txtOrigFile.acceptFileDrop = ^BOOL(NSURL * target) {
        [self setOriginalFile:target];
        return YES;
    };
    txtModFile.acceptFileDrop = ^BOOL(NSURL * target) {
        [self setModifiedFile:target];
        return YES;
    };
}

-(void)orderOut:(id)sender{
    [super orderOut:sender]; //This is what you do when you order a pizza
    txtOrigFile.acceptFileDrop = nil;
    txtModFile.acceptFileDrop = nil;
}

-(void)setOriginalFile:(NSURL*)original{
    NSString* selfile = [original path];
    [txtOrigFile setStringValue:selfile];
}

- (IBAction)btnPickOrig:(id)sender {
    NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSInteger result) {
        if(result == NSOKButton){
            [self setOriginalFile:[[fbox URLs] objectAtIndex:0]];
        }
    }];
}

-(void)setModifiedFile:(NSURL*)modified{
    NSString* selfile = [modified path];
    [txtModFile setStringValue:selfile];
}

- (IBAction)btnPickModified:(id)sender{
    NSOpenPanel *fbox = [NSOpenPanel openPanel];
    [fbox beginSheetModalForWindow:self completionHandler:^(NSInteger result) {
        if(result == NSOKButton){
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
    }
    [fbox beginSheetModalForWindow:self completionHandler:^(NSInteger result) {
        if (result == NSModalResponseOK) {
            currentFormat = (PatchFormat)ddFormats.selectedTag;
            [txtPatchFile setStringValue:fbox.URL.path];
            [lblPatchFormat setStringValue:[MPPatchEngine nameForFormat:currentFormat]];
            [btnCreatePatch setEnabled:YES];
        }
        outputPanel = nil;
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
    NSFileManager *fileManager = [NSFileManager defaultManager];
	NSString *origPath = [txtOrigFile stringValue];
	NSString *modPath = [txtModFile stringValue];
	NSString *patchPath = [txtPatchFile stringValue];
	//NSRange lastSlash = [patchPath rangeOfString:@"/" options:NSBackwardsSearch];
	
	if([fileManager fileExistsAtPath:origPath] && [fileManager fileExistsAtPath:modPath]){
		if([origPath length] > 0 && [modPath length] > 0 && [patchPath length] > 0){
			[lblStatus setStringValue:@"Now creating patch..."];
			[NSApp beginSheet:pnlPatching modalForWindow:self modalDelegate:nil didEndSelector:nil contextInfo:nil];
            //Make a sheet
            [barProgress setUsesThreadedAnimation:YES]; //Make sure it animates.
			[barProgress startAnimation:self];
			MPPatchResult* errMsg = [MPPatchEngine createPatch:currentFormat original:origPath modified:modPath output:patchPath];
			[barProgress stopAnimation:self];
			[NSApp endSheet:pnlPatching]; //Tell the sheet we're done.
			[pnlPatching orderOut:self]; //Lets hide the sheet.
			
			if(errMsg == nil){
				NSRunAlertPanel(@"Finished!",@"The patch was created sucessfully!",@"Okay",nil,nil);
			}
            else if(errMsg.IsWarning){
                NSRunAlertPanel(@"Patch creation finished with warning.", errMsg.Message, @"Okay", nil, nil);
                errMsg = nil;
            }
			else{
				NSRunAlertPanel(@"Patch creation failed.", errMsg.Message, @"Okay", nil, nil);
				errMsg = nil;
			}
		}
		else{
			NSRunAlertPanel(@"Not ready yet",@"All of the files above must be chosen before patching is possible.",@"Okay",nil,nil);
		}
	}
	else{
		NSRunAlertPanel(@"Input file(s) not found",@"The input files must be selected and should exist.",@"Okay",nil,nil);	
	}
}

- (IBAction)btnApplyMode:(id)sender {
    mbFlipWindow* flipper = [MPPatchWindow flipper];
    flipper.flipRight = NO;
    [flipper flip:self to:wndApplyPatch];
}

@end
