#import "MPPatchResult.h"

@implementation MPPatchResult
+ (instancetype)newMessage:(NSString *)message isWarning:(BOOL)warning {
    MPPatchResult *result = [self new];
    result->_status = warning ? MPPatchWarning : MPPatchFailure;
    result->_Message = [message copy];
    return result;
}

+ (instancetype)success { return [self new]; }

+ (instancetype)cancelled {
    MPPatchResult *result = [self new];
    result->_status = MPPatchCancelled;
    return result;
}

- (BOOL)IsWarning { return _status == MPPatchWarning; }
- (BOOL)published { return _status == MPPatchSuccess || self.IsWarning; }
@end
