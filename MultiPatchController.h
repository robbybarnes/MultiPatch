//
//  MultiPatchController.h
//  MultiPatcher
//
//  Created by Paul Kratt on 12/1/18.
//

#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>

@class MPPatchWindow;

NS_ASSUME_NONNULL_BEGIN

@interface MultiPatchController : NSObject<NSApplicationDelegate>
@property (weak) IBOutlet MPPatchWindow *wndApply;
@property (weak) IBOutlet NSWindow *wndPreferences;
@property (weak) IBOutlet NSButton *chkIgnoreChecksum;

- (IBAction)showPreferences:(id)sender;
- (IBAction)chkIgnoreChecksum_Changed:(id)sender;
@end

NS_ASSUME_NONNULL_END
