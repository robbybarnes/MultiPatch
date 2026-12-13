#import <Foundation/Foundation.h>

@interface MPPatchInfo : NSObject
// Bounded header and footer reads only. Descriptions are untrusted plain text.
+ (NSArray<NSArray<NSString *> *> *)rowsForURL:(NSURL *)url;
@end
