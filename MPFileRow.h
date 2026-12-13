#import <Cocoa/Cocoa.h>

@interface MPFileRow : NSView <NSDraggingDestination>
@property (nonatomic, copy) void (^acceptFileDrop)(NSURL *);
- (instancetype)initWithTarget:(id)target action:(SEL)action tag:(NSInteger)tag;
- (void)showTitle:(NSString *)title symbol:(NSString *)symbol file:(NSURL *)url placeholder:(NSString *)placeholder;
@end
