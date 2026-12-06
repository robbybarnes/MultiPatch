#import <Foundation/Foundation.h>
#import "MPPatchEngine.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        BOOL apply = argc >= 2 && [args[1] isEqual:@"--apply"];
        BOOL create = argc >= 2 && [args[1] isEqual:@"--create"];
        BOOL ignore = apply && argc == 6 && [args[2] isEqual:@"--ignore-checksum"];
        if ((!create && !apply) || argc != (ignore ? 6 : 5)) {
            fprintf(stderr, "Usage:\n  cmdMultiPatch --apply [--ignore-checksum] PATCH INPUT OUTPUT\n"
                            "  cmdMultiPatch --create ORIGINAL MODIFIED PATCH\n");
            return 1;
        }
        NSUInteger start = ignore ? 3 : 2;
        NSString *first = args[start], *second = args[start + 1], *output = args[start + 2];
        NSFileManager *manager = NSFileManager.defaultManager;
        if (![manager isReadableFileAtPath:first] || ![manager isReadableFileAtPath:second]) {
            fprintf(stderr, "Both input files must be readable.\n");
            return 1;
        }
        MPPatchResult *result;
        if (apply) {
            result = [MPPatchEngine applyPatch:first toFile:second output:output ignoreChecksum:ignore];
        } else {
            result = [MPPatchEngine createPatch:[MPPatchEngine creationFormatForPath:output]
                                       original:first modified:second output:output];
        }
        if (result) {
            fprintf(stderr, "%s\n", result.Message.UTF8String);
            return result.IsWarning ? 0 : 1;
        }
        puts(apply ? "Done patching!" : "Patch created!");
        return 0;
    }
}
