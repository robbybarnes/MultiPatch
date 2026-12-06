#import <Foundation/Foundation.h>
#import "MPPatchEngine.h"

#define MP_STR_HELPER(x) #x
#define MP_STR(x) MP_STR_HELPER(x)
#ifndef MP_CLI_VERSION
#define MP_CLI_VERSION 2.1
#endif

static void printUsage(FILE *stream) {
    fprintf(stream,
            "Usage:\n"
            "  cmdMultiPatch --apply [--ignore-checksum] PATCH INPUT OUTPUT\n"
            "  cmdMultiPatch --create [--format FORMAT] ORIGINAL MODIFIED PATCH\n"
            "  cmdMultiPatch --detect PATCH\n"
            "  cmdMultiPatch --version | --help\n"
            "\n"
            "Formats for --format: bps (delta), bps-linear, ips, ppf, xdelta, bsdiff\n");
}

static PatchFormat formatForOption(NSString *value) {
    NSString *lower = value.lowercaseString;
    if ([lower isEqualToString:@"bps"] || [lower isEqualToString:@"bps-delta"]) return BPSDELTA;
    if ([lower isEqualToString:@"bps-linear"]) return BPSPAT;
    if ([lower isEqualToString:@"ips"]) return IPSPAT;
    if ([lower isEqualToString:@"ppf"]) return PPFPAT;
    if ([lower isEqualToString:@"xdelta"] || [lower isEqualToString:@"delta"]) return XDELTAPAT;
    if ([lower isEqualToString:@"bsdiff"] || [lower isEqualToString:@"bdf"]) return BSDIFFPAT;
    return UNKNOWNPAT;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        if (argc == 2 && ([args[1] isEqualToString:@"--help"] || [args[1] isEqualToString:@"-h"])) {
            printUsage(stdout);
            return 0;
        }
        if (argc == 2 && [args[1] isEqualToString:@"--version"]) {
            printf("cmdMultiPatch %s\n", MP_STR(MP_CLI_VERSION));
            return 0;
        }
        if (argc == 3 && [args[1] isEqualToString:@"--detect"]) {
            PatchFormat detected = [MPPatchEngine detectPatchAtPath:args[2]];
            if (detected == UNKNOWNPAT) {
                fprintf(stderr, "Unrecognized or unreadable patch file.\n");
                return 1;
            }
            NSString *name = detected == BPSDELTA ? @"BPS" : [MPPatchEngine nameForFormat:detected];
            printf("%s\n", name.UTF8String);
            return 0;
        }

        BOOL apply = argc >= 2 && [args[1] isEqualToString:@"--apply"];
        BOOL create = argc >= 2 && [args[1] isEqualToString:@"--create"];
        if (!apply && !create) {
            printUsage(stderr);
            return 1;
        }

        if (apply) {
            BOOL ignore = argc == 6 && [args[2] isEqualToString:@"--ignore-checksum"];
            if (argc != (ignore ? 6 : 5)) {
                printUsage(stderr);
                return 1;
            }
            NSUInteger start = ignore ? 3 : 2;
            MPPatchResult *result = [MPPatchEngine applyPatch:args[start]
                                                       toFile:args[start + 1]
                                                       output:args[start + 2]
                                               ignoreChecksum:ignore];
            if (result) {
                fprintf(stderr, "%s\n", result.Message.UTF8String);
                return result.IsWarning ? 0 : 1;
            }
            puts("Done patching!");
            return 0;
        }

        PatchFormat format = UNKNOWNPAT;
        NSUInteger start = 2;
        if (argc == 7 && [args[2] isEqualToString:@"--format"]) {
            format = formatForOption(args[3]);
            if (format == UNKNOWNPAT) {
                fprintf(stderr, "Unsupported patch format: %s\n", args[3].UTF8String);
                return 1;
            }
            start = 4;
        } else if (argc != 5) {
            printUsage(stderr);
            return 1;
        }

        NSString *output = args[start + 2];
        if (format == UNKNOWNPAT) format = [MPPatchEngine creationFormatForPath:output];
        MPPatchResult *result = [MPPatchEngine createPatch:format
                                                  original:args[start]
                                                  modified:args[start + 1]
                                                    output:output];
        if (result) {
            fprintf(stderr, "%s\n", result.Message.UTF8String);
            return result.IsWarning ? 0 : 1;
        }
        puts("Patch created!");
        return 0;
    }
}
