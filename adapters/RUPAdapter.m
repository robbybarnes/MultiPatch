//
//  RUPAdapter.m
//  MultiPatcher
//
//  Created by Paul Kratt on 12/9/18.
//

#import "RUPAdapter.h"
#include "librup.h"

#import "MPCopyInput.h"

@implementation RUPAdapter
+(MPPatchResult*)ApplyPatch:(NSString*)patch toFile:(NSString*)input andCreate:(NSString*)output{
    if (!MPCopyInput(input, output)) {
        return [MPPatchResult newMessage:@"Could not copy the original into the temporary output." isWarning:NO];
    }
    NSString *scratch = [output.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"ninja.src"];
    int result = rup2_apply(patch.fileSystemRepresentation, output.fileSystemRepresentation, scratch.fileSystemRepresentation);
    if(result != 0){
        switch(result){
            case RUP_WRONG_FORMAT:
                return [MPPatchResult newMessage:@"The patch provided is not in a supported format. Only Ninja 2 RUP patches can be applied." isWarning:NO];
            case RUP_UNREADABLE_FILE:
                return [MPPatchResult newMessage:@"The patch provided was not readable." isWarning:NO];
            case RUP_IO_ERROR:
                return [MPPatchResult newMessage:@"Could not read or write the file being patched. Check the destination has free space and try again." isWarning:NO];
            case RUP_UNIF_RESIZE:
                return [MPPatchResult newMessage:@"This patch changes the ROM size. The UNIF bank layout cannot be resized safely." isWarning:NO];
            case RUP_WRONG_TARGET:
                return [MPPatchResult newMessage:@"The file you tried to patch is not a valid ROM of the type this patch expects." isWarning:NO];
            case RUP_MD5_MISMATCH:
                return [MPPatchResult newMessage:@"File mismatch. This means the file that you tried to patch is the wrong file or wrong version of that file. It is not possible to override this error, you must patch the correct file." isWarning:NO];
            case RUP_BAD_PATCH:
                return [MPPatchResult newMessage:@"The patch is damaged or invalid. It contains an unrecognised command or describes data that does not match the file." isWarning:NO];
            default:
                return [MPPatchResult newMessage:@"Could not apply the Ninja 2 patch." isWarning:NO];
        }
    }
    return nil; //Success!
}

+(MPPatchResult*)CreatePatch:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    return [MPPatchResult newMessage:@"Oops, RUP creation not supported." isWarning:NO]; //Success! :-(
}

@end
