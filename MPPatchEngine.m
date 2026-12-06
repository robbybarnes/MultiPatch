#import "MPPatchEngine.h"
#import "IPSAdapter.h"
#import "BPSAdapter.h"
#import "PPFAdapter.h"
#import "UPSAdapter.h"
#import "RUPAdapter.h"
#import "XDeltaAdapter.h"
#import "BSdiffAdapter.h"

typedef struct {
    PatchFormat format;
    NSString *name;
    NSString *extensions;
    const char *signature;
    BOOL canCreate;
} MPFormatInfo;

// The first matching encoder is the default for a CLI output extension.
static const MPFormatInfo formats[] = {
    { BPSDELTA, @"Delta BPS", @"bps", "BPS1", YES },
    { BPSPAT, @"Linear BPS", @"bps", NULL, YES },
    { IPSPAT, @"IPS", @"ips", "PATCH", YES },
    { PPFPAT, @"PPF", @"ppf", "PPF", YES },
    { XDELTAPAT, @"XDelta", @"delta xdelta dat", "\xD6\xC3\xC4", YES },
    { BSDIFFPAT, @"BSDiff", @"bdf bsdiff", "BSDIFF40", YES },
    { UPSPAT, @"UPS", @"ups", "UPS1", NO },
    { RUPPAT, @"Ninja 2 (RUP)", @"rup", "NINJA2", NO },
};
#define MPFormatCount (sizeof(formats) / sizeof(formats[0]))

static const MPFormatInfo *infoForFormat(PatchFormat format) {
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        if (formats[i].format == format) return &formats[i];
    }
    return NULL;
}

@implementation MPPatchEngine
+ (PatchFormat)detectPatchAtPath:(NSString *)path {
    unsigned char header[8];
    FILE *file = fopen(path.fileSystemRepresentation, "rb");
    if (!file) return UNKNOWNPAT;
    size_t count = fread(header, 1, sizeof(header), file);
    fclose(file);
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        const char *signature = formats[i].signature;
        if (signature && count >= strlen(signature) && !memcmp(header, signature, strlen(signature))) {
            return formats[i].format;
        }
    }
    return UNKNOWNPAT;
}

+ (PatchFormat)creationFormatForPath:(NSString *)path {
    NSString *ext = path.pathExtension.lowercaseString;
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        if (formats[i].canCreate && [[formats[i].extensions componentsSeparatedByString:@" "] containsObject:ext]) {
            return formats[i].format;
        }
    }
    return UNKNOWNPAT;
}

+ (NSArray<NSNumber *> *)creationFormats {
    NSMutableArray *result = [NSMutableArray array];
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        if (formats[i].canCreate) [result addObject:@(formats[i].format)];
    }
    return result;
}

+ (NSString *)nameForFormat:(PatchFormat)format {
    const MPFormatInfo *info = infoForFormat(format);
    return info ? info->name : @"Unknown format";
}

+ (NSString *)extensionForFormat:(PatchFormat)format {
    const MPFormatInfo *info = infoForFormat(format);
    return info ? [[info->extensions componentsSeparatedByString:@" "] firstObject] : nil;
}

+ (MPPatchResult *)applyPatch:(NSString *)patch toFile:(NSString *)source output:(NSString *)output
               ignoreChecksum:(BOOL)ignoreChecksum {
    switch ([self detectPatchAtPath:patch]) {
        case IPSPAT: return [IPSAdapter ApplyPatch:patch toFile:source andCreate:output];
        case BPSDELTA: return [BPSAdapter ApplyPatch:patch toFile:source andCreate:output ignoreChecksum:ignoreChecksum];
        case XDELTAPAT: return [XDeltaAdapter ApplyPatch:patch toFile:source andCreate:output ignoreChecksum:ignoreChecksum];
        case BSDIFFPAT: return [BSdiffAdapter ApplyPatch:patch toFile:source andCreate:output];
        case PPFPAT: return [PPFAdapter ApplyPatch:patch toFile:source andCreate:output];
        case RUPPAT: return [RUPAdapter ApplyPatch:patch toFile:source andCreate:output];
        case UPSPAT: return [UPSAdapter ApplyPatch:patch toFile:source andCreate:output];
        default: return [MPPatchResult newMessage:@"Unrecognized or unreadable patch file." isWarning:NO];
    }
}

+ (MPPatchResult *)createPatch:(PatchFormat)format original:(NSString *)source
                     modified:(NSString *)modified output:(NSString *)output {
    switch (format) {
        case IPSPAT: return [IPSAdapter CreatePatch:source withMod:modified andCreate:output];
        case BPSDELTA: return [BPSAdapter CreatePatchDelta:source withMod:modified andCreate:output];
        case BPSPAT: return [BPSAdapter CreatePatchLinear:source withMod:modified andCreate:output];
        case BSDIFFPAT: return [BSdiffAdapter CreatePatch:source withMod:modified andCreate:output];
        case XDELTAPAT: return [XDeltaAdapter CreatePatch:source withMod:modified andCreate:output];
        case PPFPAT: return [PPFAdapter CreatePatch:source withMod:modified andCreate:output];
        default: return [MPPatchResult newMessage:@"Cannot create a patch in this format." isWarning:NO];
    }
}
@end
