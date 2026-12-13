//
//  IPSAdapter.m
//  MultiPatch
//

#import "IPSAdapter.h"
#include <stdint.h>
#include <sys/stat.h>
#include "flips/flips.h"

@implementation IPSAdapter
+(MPPatchResult*)ApplyPatch:(NSString*)patch toFile:(NSString*)input andCreate:(NSString*)output{
    // Flips tracks IPS output sizes in 32 bits and would silently cut a larger file short.
    struct stat inputInfo;
    if (stat([input fileSystemRepresentation], &inputInfo) == 0 && inputInfo.st_size > (off_t)UINT32_MAX) {
        return [MPPatchResult newMessage:@"Failed to apply IPS patch: The file to patch is larger than 4 GB, which IPS patching cannot handle." isWarning:NO];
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
        return [MPPatchResult newMessage:[@"Failed to apply IPS patch: " stringByAppendingFormat:@"%s", result.description] isWarning:NO];
    }
    return nil;
}

+(MPPatchResult*)CreatePatch:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    struct stat original, modified;
    if (stat(orig.fileSystemRepresentation, &original) || stat(modify.fileSystemRepresentation, &modified))
        return [MPPatchResult newMessage:@"Could not read the IPS input files." isWarning:NO];
    if (original.st_size > UINT32_MAX || modified.st_size > (1 << 24) ||
        (modified.st_size == (1 << 24) && original.st_size > modified.st_size))
        return [MPPatchResult newMessage:@"These files exceed IPS size limits. Use XDelta for larger files." isWarning:NO];
    struct manifestinfo manifestinfo={false, false, NULL};
    errorinfo result = CreatePatch([orig fileSystemRepresentation], [modify fileSystemRepresentation], patchtype::ty_ips, &manifestinfo, [output fileSystemRepresentation]);
    
    if(result.level == el_warning){
        return [MPPatchResult newMessage:[@"Warning: " stringByAppendingFormat:@"%s", result.description] isWarning:YES];
    }
    else if(result.level != el_ok){
        return [MPPatchResult newMessage:[@"Failed to create IPS patch: " stringByAppendingFormat:@"%s", result.description] isWarning:NO];
    }
    return nil;
}
@end
