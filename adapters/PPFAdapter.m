//
//  PPFAdapter.m
//  MultiPatch
//

#import "PPFAdapter.h"
#include "ppf3.h"

#import "MPCopyInput.h"

@implementation PPFAdapter
+(MPPatchResult*)ApplyPatch:(NSString*)patch toFile:(NSString*)input andCreate:(NSString*)output{
    if (!MPCopyInput(input, output)) {
        return [MPPatchResult newMessage:@"Could not copy the original into the temporary output." isWarning:NO];
    }
    int result = applyPPF([output fileSystemRepresentation], [patch fileSystemRepresentation]);
    if(result != 0){
        switch(result){
            case PPFERROR_VERSION_UNSUPPORTED:
                return [MPPatchResult newMessage:@"The version of this PPF file is unsupported." isWarning:NO];
            case PPFERROR_NO_UNDO_DATA:
                return [MPPatchResult newMessage:@"The PPF File has no Undo data." isWarning:NO];
            case PPFERROR_PATCH_VALIDATION_FAILED:
                return [MPPatchResult newMessage:@"The PPF Patch failed validation." isWarning:NO];
            case PPFERROR_WRONG_INPUT_SIZE:
                return [MPPatchResult newMessage:@"The file you want to patch is not correct file for this PPF patch." isWarning:NO];
            case PPFERROR_FAILED_TO_OPEN:
                return [MPPatchResult newMessage:@"Failed to open one of the files that you selected." isWarning:NO];
            case PPFERROR_PATCH_CORRUPT:
                return [MPPatchResult newMessage:@"The PPF patch is truncated or corrupt." isWarning:NO];
            case PPFERROR_WRITE_FAILED:
                return [MPPatchResult newMessage:@"Could not write the patched file. Check the destination has free space and try again." isWarning:NO];
        }
        return [MPPatchResult newMessage:@"Unexpected error applying PPF Patch." isWarning:NO];
    }
    return nil; //Success!
}

+(MPPatchResult*)CreatePatch:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    int result = makePPF([orig fileSystemRepresentation], [modify fileSystemRepresentation], [output fileSystemRepresentation]);
    if(result != 0){
        switch(result){
            case PPFERROR_FAILED_TO_OPEN:
                return [MPPatchResult newMessage:@"Failed to open one of the files that you selected." isWarning:NO];
            case PPFERROR_WRONG_INPUT_SIZE:
                return [MPPatchResult newMessage:@"The size of the files you want to create a patch for are not the same, or are empty." isWarning:NO];
            case PPFERROR_FAILED_TO_CREATE:
                return [MPPatchResult newMessage:@"Failed to create a new file at the selected output location." isWarning:NO];
            case PPFERROR_HEADER_FAILED:
                return [MPPatchResult newMessage:@"Failed to create a header for the patch." isWarning:NO];
            case PPFERROR_OUT_OF_MEMORY:
                return [MPPatchResult newMessage:@"Not enough memory is available to create a patch for the selected input files." isWarning:NO];
        }
        return [MPPatchResult newMessage:@"Unexpected error creating PPF Patch." isWarning:NO];
    }
    return nil;
}
@end
