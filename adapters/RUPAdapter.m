//
//  RUPAdapter.m
//  MultiPatcher
//
//  Created by Paul Kratt on 12/9/18.
//

#import "RUPAdapter.h"
#include "librup.h"

#include <copyfile.h>
#include <sys/stat.h>

@implementation RUPAdapter
+(MPPatchResult*)ApplyPatch:(NSString*)patch toFile:(NSString*)input andCreate:(NSString*)output{
    if (copyfile(input.fileSystemRepresentation, output.fileSystemRepresentation, NULL, COPYFILE_DATA) ||
        chmod(output.fileSystemRepresentation, 0600)) {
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
            case RUP_MD5_MISMATCH:
                return [MPPatchResult newMessage:@"File mismatch. This means the file that you tried to patch is the wrong file or wrong version of that file. It is not possible to override this error, you must patch the correct file." isWarning:NO];
            case RUP_BAD_PATCH:
                return [MPPatchResult newMessage:@"The patch you tried to apply contains an unrecognised command. The patch could be invalid, or this patcher didn't do something correctly." isWarning:NO];
            default:
                return [MPPatchResult newMessage:@"Something went so wrong that I don't even know what the error message for it is." isWarning:NO];
        }
    }
    return nil; //Success!
}

+(MPPatchResult*)CreatePatch:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    return [MPPatchResult newMessage:@"Oops, RUP creation not supported." isWarning:NO]; //Success! :-(
}

@end
