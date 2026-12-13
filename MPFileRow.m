#import "MPFileRow.h"

@implementation MPFileRow {
    NSImageView *_icon;
    NSTextField *_role, *_detail;
    NSButton *_button;
}

- (instancetype)initWithTarget:(id)target action:(SEL)action tag:(NSInteger)tag {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _icon = [NSImageView new];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:23 weight:NSFontWeightRegular];
    _icon.contentTintColor = NSColor.controlAccentColor;
    _role = [NSTextField labelWithString:@""];
    _role.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    _detail = [NSTextField labelWithString:@""];
    _detail.font = [NSFont systemFontOfSize:12];
    _detail.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _detail.maximumNumberOfLines = 1;
    [_detail setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    _button = [NSButton buttonWithTitle:@"" target:target action:action];
    _button.tag = tag;
    for (NSView *view in @[_icon, _role, _detail, _button]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:66],
        [_icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:15],
        [_icon.widthAnchor constraintEqualToConstant:30],
        [_icon.heightAnchor constraintEqualToConstant:32],
        [_icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_role.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:12],
        [_role.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:-1],
        [_detail.leadingAnchor constraintEqualToAnchor:_role.leadingAnchor],
        [_detail.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:2],
        [_detail.trailingAnchor constraintLessThanOrEqualToAnchor:_button.leadingAnchor constant:-12],
        [_button.widthAnchor constraintGreaterThanOrEqualToConstant:90],
        [_button.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [_button.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
    ]];
    return self;
}

- (void)showTitle:(NSString *)title symbol:(NSString *)symbol file:(NSURL *)url placeholder:(NSString *)placeholder {
    _role.stringValue = title;
    _icon.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    _button.title = self.acceptFileDrop ? (url ? @"Change…" : @"Choose…") : @"Save As…";
    _button.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", _button.title, title];
    _detail.stringValue = url ? url.path.stringByAbbreviatingWithTildeInPath : placeholder;
    _detail.textColor = url ? NSColor.labelColor : NSColor.secondaryLabelColor;
    _detail.toolTip = url.path;
    _detail.selectable = (url != nil);
    if (self.acceptFileDrop) [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
}

- (NSURL *)fileFromDrag:(id<NSDraggingInfo>)sender {
    if (!self.acceptFileDrop || self.window.attachedSheet) return nil;
    NSArray *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    if (urls.count != 1) return nil;
    NSURL *url = urls.firstObject;
    NSNumber *regular = nil;
    return [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] && regular.boolValue ? url : nil;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    BOOL valid = [self fileFromDrag:sender] != nil;
    if (valid) _role.textColor = NSColor.controlAccentColor;
    return valid ? NSDragOperationCopy : NSDragOperationNone;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender { _role.textColor = NSColor.labelColor; }

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _role.textColor = NSColor.labelColor;
    NSURL *url = [self fileFromDrag:sender];
    if (!url) return NO;
    self.acceptFileDrop(url);
    return YES;
}
@end
