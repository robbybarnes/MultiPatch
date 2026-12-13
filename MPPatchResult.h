#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, MPPatchStatus) {
    MPPatchSuccess, MPPatchWarning, MPPatchFailure, MPPatchCancelled
};

@interface MPPatchResult : NSObject
+ (instancetype)newMessage:(NSString *)message isWarning:(BOOL)warning;
+ (instancetype)success;
+ (instancetype)cancelled;
@property (readonly) MPPatchStatus status;
@property (readonly) BOOL IsWarning;
@property (readonly) BOOL published;
@property (readonly, copy) NSString *Message;
@property (copy) NSString *verification;
@end
