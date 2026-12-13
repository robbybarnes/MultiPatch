#import "MPPatchWindow.h"
#import "MPFileRow.h"
#import "MPPatchEngine.h"
#import "MPPatchInfo.h"
#import "MPPatchPanel.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// A save selection authorizes one job. Each mode remembers its own suggested folder.
@interface MPForm : NSObject
@property (strong) NSURL *first, *second, *directory;
@property (strong) MPOutputSelection *output;
@property PatchFormat format;
@end
@implementation MPForm
@end

@implementation MPPatchWindow {
    MPForm *_apply, *_create, *_form;
    MPFileRow *_first, *_second, *_destination;
    NSToolbarItemGroup *_mode;
    NSToolbarItem *_info;
    NSButton *_primary;
    NSImageView *_statusIcon;
    NSTextField *_status;
    NSPopUpButton *_formats;
    BOOL _ignoreChecksum;
}

- (instancetype)init {
    NSSize size = NSMakeSize(584, 310);
    self = [super initWithContentRect:(NSRect){NSZeroPoint, size}
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    if (!self) return nil;
    self.title = @"MultiPatch";
    self.releasedWhenClosed = NO;
    self.restorable = NO;
    self.tabbingMode = NSWindowTabbingModeDisallowed;
    _apply = [MPForm new];
    _create = [MPForm new];
    _create.format = BPSDELTA;
    _form = _apply;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"MultiPatch"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    if (@available(macOS 13.0, *)) toolbar.centeredItemIdentifiers = [NSSet setWithObject:@"Mode"];
    self.toolbarStyle = NSWindowToolbarStyleUnified;
    self.toolbar = toolbar;
    [self setContentSize:size];
    [self buildForm];
    [self refresh];
    [self center];
    return self;
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[NSToolbarFlexibleSpaceItemIdentifier, @"Mode", NSToolbarFlexibleSpaceItemIdentifier, @"Info", @"Settings"];
}

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    if ([identifier isEqualToString:@"Mode"]) {
        _mode = [NSToolbarItemGroup groupWithItemIdentifier:identifier titles:@[@"Apply", @"Create"]
            selectionMode:NSToolbarItemGroupSelectionModeSelectOne labels:nil target:self action:@selector(modeChanged:)];
        _mode.controlRepresentation = NSToolbarItemGroupControlRepresentationExpanded;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
        if (@available(macOS 27.0, *)) _mode.role = NSToolbarItemGroupRoleTabs;
#endif
        _mode.selectedIndex = _form == _create ? 1 : 0;
        return _mode;
    }
    BOOL info = [identifier isEqualToString:@"Info"];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = info ? @"Patch Info" : @"Settings";
    item.toolTip = info ? @"Show patch information (⌘I)" : @"Settings (⌘,)";
    item.image = [NSImage imageWithSystemSymbolName:info ? @"info.circle" : @"gearshape" accessibilityDescription:item.label];
    item.target = self;
    item.action = info ? @selector(showPatchInfo:) : @selector(showPreferences:);
    item.autovalidates = NO;
    if (info) {
        _info = item;
        item.enabled = _form == _apply && _apply.first != nil;
    }
    return item;
}

- (NSBox *)groupWithRows:(NSArray<MPFileRow *> *)rows {
    NSBox *box = [NSBox new];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.contentViewMargins = NSZeroSize;
    box.cornerRadius = 14;
    box.fillColor = NSColor.controlBackgroundColor;
    box.borderColor = NSColor.separatorColor;
    box.borderWidth = 0.5;
    NSView *content = box.contentView;
    MPFileRow *previous = nil;
    for (MPFileRow *row in rows) {
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [row.topAnchor constraintEqualToAnchor:previous ? previous.bottomAnchor : content.topAnchor],
            [row.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:content.trailingAnchor]
        ]];
        if (previous) {
            NSBox *divider = [NSBox new];
            divider.boxType = NSBoxSeparator;
            divider.translatesAutoresizingMaskIntoConstraints = NO;
            [content addSubview:divider];
            [NSLayoutConstraint activateConstraints:@[
                [divider.centerYAnchor constraintEqualToAnchor:row.topAnchor],
                [divider.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:57],
                [divider.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16]
            ]];
        }
        previous = row;
    }
    [box.heightAnchor constraintEqualToConstant:66 * rows.count + 2].active = YES;
    return box;
}

- (void)buildForm {
    _first = [[MPFileRow alloc] initWithTarget:self action:@selector(chooseInput:) tag:0];
    _second = [[MPFileRow alloc] initWithTarget:self action:@selector(chooseInput:) tag:1];
    _destination = [[MPFileRow alloc] initWithTarget:self action:@selector(chooseOutput:) tag:2];
    __weak typeof(self) weakSelf = self;
    _first.acceptFileDrop = ^(NSURL *url) { [weakSelf setInput:url atIndex:0]; };
    _second.acceptFileDrop = ^(NSURL *url) { [weakSelf setInput:url atIndex:1]; };
    NSBox *inputs = [self groupWithRows:@[_first, _second]];
    NSBox *output = [self groupWithRows:@[_destination]];
    _primary = [NSButton buttonWithTitle:@"Apply Patch" target:self action:@selector(run:)];
    _primary.keyEquivalent = @"\r";
    _primary.controlSize = NSControlSizeLarge;
    _primary.bezelColor = NSColor.controlAccentColor;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) _primary.bezelStyle = NSBezelStyleGlass;
#endif
    _formats = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (NSNumber *value in MPPatchEngine.creationFormats) {
        [_formats addItemWithTitle:[MPPatchEngine nameForFormat:value.integerValue]];
        _formats.lastItem.tag = value.integerValue;
    }
    _formats.accessibilityLabel = @"Patch format";
    _formats.target = self;
    _formats.action = @selector(formatChanged:);
    _statusIcon = [NSImageView new];
    _status = [NSTextField labelWithString:@""];
    _status.font = [NSFont systemFontOfSize:12];
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    NSView *content = self.contentView;
    for (NSView *view in @[inputs, output, _primary, _statusIcon, _status, _formats]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [inputs.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [inputs.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [inputs.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [output.leadingAnchor constraintEqualToAnchor:inputs.leadingAnchor],
        [output.trailingAnchor constraintEqualToAnchor:inputs.trailingAnchor],
        [output.topAnchor constraintEqualToAnchor:inputs.bottomAnchor constant:14],
        [_primary.trailingAnchor constraintEqualToAnchor:inputs.trailingAnchor],
        [_primary.widthAnchor constraintGreaterThanOrEqualToConstant:128],
        [_primary.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-19],
        [_statusIcon.leadingAnchor constraintEqualToAnchor:inputs.leadingAnchor constant:2],
        [_statusIcon.centerYAnchor constraintEqualToAnchor:_primary.centerYAnchor],
        [_statusIcon.widthAnchor constraintEqualToConstant:18],
        [_status.leadingAnchor constraintEqualToAnchor:_statusIcon.trailingAnchor constant:6],
        [_status.trailingAnchor constraintLessThanOrEqualToAnchor:_primary.leadingAnchor constant:-10],
        [_status.centerYAnchor constraintEqualToAnchor:_primary.centerYAnchor],
        [_formats.leadingAnchor constraintEqualToAnchor:inputs.leadingAnchor],
        [_formats.centerYAnchor constraintEqualToAnchor:_primary.centerYAnchor],
        [_formats.widthAnchor constraintGreaterThanOrEqualToConstant:135]
    ]];
}

- (void)refresh {
    BOOL creating = _form == _create;
    BOOL unknown = !creating && _form.first && _form.format == UNKNOWNPAT;
    NSString *title = @"Patch File";
    if (_form.first && !creating && !unknown)
        title = [title stringByAppendingFormat:@"  ·  %@", [MPPatchEngine detectedNameForFormat:_form.format]];
    [_first showTitle:creating ? @"Original File" : title symbol:creating ? @"doc" : @"doc.badge.gearshape"
        file:_form.first placeholder:creating ? @"Drop the original file here" : @"Drop a patch here"];
    [_second showTitle:creating ? @"Modified File" : @"Original File" symbol:creating ? @"doc.text" : @"doc"
        file:_form.second placeholder:creating ? @"Drop the edited version here" : @"Drop the file to patch here"];
    [_destination showTitle:creating ? @"Patch File" : @"Patched File" symbol:@"square.and.arrow.down"
        file:_form.output.url placeholder:creating ? @"Choose where to save the patch" : @"Choose where to save the result"];
    _mode.selectedIndex = creating ? 1 : 0;
    _info.enabled = !creating && _form.first != nil;
    _formats.hidden = !creating;
    [_formats selectItemWithTag:_create.format];
    _status.hidden = _statusIcon.hidden = creating;
    BOOL warning = unknown || _ignoreChecksum;
    _status.textColor = warning ? NSColor.labelColor : NSColor.secondaryLabelColor;
    _statusIcon.contentTintColor = warning ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    _statusIcon.image = [NSImage imageWithSystemSymbolName:warning ? @"exclamationmark.triangle.fill" : @"checkmark.shield"
        accessibilityDescription:nil];
    NSString *status = @"Automatic verification when available";
    if (_apply.format == IPSPAT || _apply.format == BSDIFFPAT) status = @"This format has no file checksum";
    if (_apply.format == PPFPAT) status = @"Source block checked when available";
    if (_apply.format == XDELTAPAT) status = @"Output windows checked when available";
    if (_ignoreChecksum) status = @"BPS and XDelta checksum checks are off";
    _status.stringValue = unknown ? @"Unrecognized or unreadable patch." : status;
    _primary.title = creating ? @"Create Patch" : @"Apply Patch";
    _primary.enabled = _form.first && _form.second && _form.output && !unknown;
}

- (void)selectMode:(NSInteger)index {
    _form = index == 1 ? _create : _apply;
    [self refresh];
}

- (void)modeChanged:(id)sender { [self selectMode:_mode.selectedIndex]; }

- (void)formatChanged:(NSPopUpButton *)sender {
    if (_create.format != sender.selectedTag) _create.output = nil;
    _create.format = sender.selectedTag;
    [self refresh];
}

- (void)setInput:(NSURL *)url atIndex:(NSInteger)index {
    NSURL *previous = index == 0 ? _form.first : _form.second;
    if (previous) _form.output = nil;
    if (index == 0) {
        _form.first = url;
        if (_form == _apply) _form.format = [MPPatchEngine detectPatchAtPath:url.path];
    } else {
        _form.second = url;
    }
    [self refresh];
}

- (void)setOutput:(NSURL *)url {
    _form.output = url ? [[MPOutputSelection alloc] initWithURL:url] : nil;
    if (url) _form.directory = url.URLByDeletingLastPathComponent;
    [self refresh];
}

- (void)openPatchURL:(NSURL *)patch {
    if (self.attachedSheet) { NSBeep(); return; }
    [self selectMode:0];
    [self setInput:patch atIndex:0];
    if (self.miniaturized) [self deminiaturize:nil];
    [self makeKeyAndOrderFront:nil];
}

- (IBAction)openPatch:(id)sender {
    if (self.attachedSheet) return;
    [self selectMode:0];
    [self chooseInput:nil];
}

- (void)chooseInput:(NSButton *)sender {
    if (self.attachedSheet) return;
    NSInteger index = sender.tag;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.message = _form == _create ? (index ? @"Choose the modified file" : @"Choose the original file") :
        (index ? @"Choose the file to patch" : @"Choose a patch file");
    panel.directoryURL = (index ? (_form.second ?: _form.first) : _form.first).URLByDeletingLastPathComponent;
    [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) [self setInput:panel.URL atIndex:index];
    }];
}

- (IBAction)chooseOutput:(id)sender {
    if (self.attachedSheet) return;
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.directoryURL = _form.directory ?: _form.second.URLByDeletingLastPathComponent;
    NSString *stem = _form.second.lastPathComponent.stringByDeletingPathExtension;
    if (_form == _create) {
        NSArray *extensions = [MPPatchEngine extensionsForFormat:_create.format];
        NSString *ext = extensions.firstObject;
        NSMutableArray *types = [NSMutableArray array];
        for (NSString *extension in extensions) {
            UTType *type = [UTType typeWithFilenameExtension:extension];
            if (type && ![types containsObject:type]) [types addObject:type];
        }
        panel.allowedContentTypes = types;
        panel.nameFieldStringValue = [(stem ?: @"Patch") stringByAppendingPathExtension:ext];
    } else {
        NSString *name = stem ? [stem stringByAppendingString:@" (patched)"] : @"Patched File";
        NSString *ext = _form.second.pathExtension;
        if (ext.length) {
            UTType *type = [UTType typeWithFilenameExtension:ext];
            if (type) panel.allowedContentTypes = @[type];
            panel.allowsOtherFileTypes = YES;
        }
        panel.nameFieldStringValue = ext.length ? [name stringByAppendingPathExtension:ext] : name;
    }
    panel.extensionHidden = NO;
    if (_form.output) panel.nameFieldStringValue = _form.output.url.lastPathComponent;
    [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) [self setOutput:panel.URL];
    }];
}

- (IBAction)showPatchInfo:(id)sender {
    if (self.attachedSheet || !_info.enabled) return;
    NSArray *rows = [MPPatchInfo rowsForURL:_apply.first];
    NSAlert *alert = [NSAlert new];
    alert.messageText = _apply.first.lastPathComponent;
    alert.informativeText = rows.count ? @"Values declared by the patch. Checks run when you apply it." :
        @"Couldn’t read the patch file.";
    if (rows.count) {
        NSView *details = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 404, 0)];
        CGFloat y = 0;
        for (NSArray<NSString *> *pair in rows.reverseObjectEnumerator) {
            NSTextField *key = [NSTextField labelWithString:pair[0]];
            key.textColor = NSColor.secondaryLabelColor;
            key.frame = NSMakeRect(0, y, 108, 20);
            NSTextField *value = [NSTextField wrappingLabelWithString:pair[1]];
            value.selectable = YES;
            value.maximumNumberOfLines = 3;
            value.lineBreakMode = NSLineBreakByTruncatingTail;
            value.preferredMaxLayoutWidth = 288;
            CGFloat height = MAX(20, value.fittingSize.height);
            value.frame = NSMakeRect(116, y, 288, height);
            [key setFrameOrigin:NSMakePoint(0, y + height - 20)];
            [details addSubview:key];
            [details addSubview:value];
            y += height + 5;
        }
        [details setFrameSize:NSMakeSize(404, y)];
        alert.accessoryView = details;
    }
    [alert beginSheetModalForWindow:self completionHandler:nil];
}

- (IBAction)showPreferences:(id)sender {
    if (self.attachedSheet) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Checksum Settings";
    alert.informativeText = @"Ignoring checksum failures can produce a damaged file. This setting affects BPS and XDelta and resets when you quit MultiPatch.";
    NSButton *option = [NSButton checkboxWithTitle:@"Ignore checksum failures for this session" target:nil action:nil];
    option.state = _ignoreChecksum ? NSControlStateValueOn : NSControlStateValueOff;
    [option sizeToFit];
    alert.accessoryView = option;
    [alert addButtonWithTitle:@"Done"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) {
            self->_ignoreChecksum = option.state == NSControlStateValueOn;
            [self refresh];
        }
    }];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(showPatchInfo:)) return !self.attachedSheet && _info.enabled;
    if (item.action == @selector(chooseOutput:)) return !self.attachedSheet;
    return [super validateMenuItem:item];
}

- (void)run:(id)sender {
    if (self.attachedSheet || !_primary.enabled) return;
    MPForm *form = _form;
    BOOL creating = form == _create;
    if (![form.output isCurrent]) {
        [self setOutput:nil];
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Choose the Destination Again";
        alert.informativeText = @"The destination has changed or is unavailable. Use Save As to confirm where to write the file.";
        [alert beginSheetModalForWindow:self completionHandler:nil];
        return;
    }
    NSURL *first = form.first, *second = form.second, *output = form.output.url;
    PatchFormat format = form.format;
    BOOL ignore = _ignoreChecksum;
    [self runOperation:creating ? @"Creating patch…" : @"Applying patch…" output:output
        successTitle:creating ? @"Patch Created" : @"Patch Applied" work:^MPPatchResult *{
            if (creating) return [MPPatchEngine createPatch:format original:first.path modified:second.path output:output.path];
            return [MPPatchEngine applyPatch:first.path toFile:second.path output:output.path ignoreChecksum:ignore];
        } completion:^{
            form.output = nil;
            [self refresh];
        }];
}
@end
