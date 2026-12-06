//
//  UPSAdapter.m
//  MultiPatcher
//

#import "UPSAdapter.h"
#include "MPFlipsValidate.h"
#include "flips/flips.h"

@implementation UPSAdapter
+(MPPatchResult*)ApplyPatch:(NSString*)patch toFile:(NSString*)input andCreate:(NSString*)output{
    MPFlipsValidationResult check = MPValidateUPSPatch([patch fileSystemRepresentation],
                                                       [input fileSystemRepresentation]);
    if (check == MPFlipsUnreadable) {
        return [MPPatchResult newMessage:@"Failed to apply UPS patch: Couldn't read input patch." isWarning:NO];
    } else if (check == MPFlipsTooBig) {
        return [MPPatchResult newMessage:@"Failed to apply UPS patch: These files are too big for this program to handle." isWarning:NO];
    } else if (check != MPFlipsValid) {
        return [MPPatchResult newMessage:@"Failed to apply UPS patch: This patch is broken and can't be used." isWarning:NO];
    }

    struct manifestinfo manifestinfo={false, false, NULL};
    errorinfo result = ApplyPatch([patch fileSystemRepresentation],
                                  [input fileSystemRepresentation], NO, // Do not verify input param
                                  [output fileSystemRepresentation], &manifestinfo, NO);
    
    // Flips writes the output for every level below el_notthis, such as an IPS that changed nothing.
    if(result.level != el_ok && result.level < el_notthis){
        return [MPPatchResult newMessage:[@"Warning: " stringByAppendingFormat:@"%s", result.description] isWarning:YES];
    }
    else if(result.level != el_ok){
        return [MPPatchResult newMessage:[@"Failed to apply UPS patch: " stringByAppendingFormat:@"%s", result.description] isWarning:NO];
    }
    return nil;
}

+(MPPatchResult*)CreatePatch:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    return [MPPatchResult newMessage:@"Oops, UPS creation not supported anymore." isWarning:NO];
}
@end
