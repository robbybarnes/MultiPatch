//
//  BPSAdapter.mm
//  MultiPatch
//

#import "BPSAdapter.h"
#include "MPFlipsValidate.h"
#include "flips/flips.h"

namespace {

class MPHeaderStrippedFile : public file {
    file *child;
public:
    explicit MPHeaderStrippedFile(file *child) : child(child) {}
    size_t len() override { return child->len() - 512; }
    bool read(uint8_t *target, size_t start, size_t len) override {
        return child->read(target, start + 512, len);
    }
    ~MPHeaderStrippedFile() override { delete child; }
};

static MPPatchResult *resultForCreateError(enum bpserror err, size_t sourceLen, size_t targetLen) {
    switch (err) {
        case bps_ok:
            if (sourceLen > targetLen) {
                return [MPPatchResult newMessage:@"Warning: The patch was created, but the input file is larger than the output file. Double check whether you've gotten them backwards."
                                       isWarning:YES];
            }
            return nil;
        case bps_identical:
            return [MPPatchResult newMessage:@"Warning: The files are identical! The patch will do nothing."
                                   isWarning:YES];
        case bps_too_big:
        case bps_out_of_mem:
            return [MPPatchResult newMessage:@"Failed to create BPS patch: These files are too big for this program to handle."
                                   isWarning:NO];
        case bps_canceled:
            return [MPPatchResult newMessage:@"Failed to create BPS patch: Patch creation was canceled."
                                   isWarning:NO];
        default:
            return [MPPatchResult newMessage:@"Failed to create BPS patch." isWarning:NO];
    }
}

static MPPatchResult *createBPS(NSString *orig, NSString *modify, NSString *output, BOOL delta) {
    const char *origPath = orig.fileSystemRepresentation;
    const char *modPath = modify.fileSystemRepresentation;
    const char *outPath = output.fileSystemRepresentation;

    struct mem metadata = {NULL, 0};
    struct mem patchmem = {NULL, 0};
    enum bpserror err = bps_io;
    size_t sourceLen = 0, targetLen = 0;

    if (delta) {
        file *origFile = file::create(origPath);
        file *modFile = origFile ? file::create(modPath) : NULL;
        if (!origFile || !modFile) {
            delete modFile;
            delete origFile;
            return [MPPatchResult newMessage:@"Failed to create BPS patch: Couldn't read input file." isWarning:NO];
        }
        if (shouldRemoveHeader(origPath, origFile->len())) origFile = new MPHeaderStrippedFile(origFile);
        if (shouldRemoveHeader(modPath, modFile->len())) modFile = new MPHeaderStrippedFile(modFile);
        sourceLen = origFile->len();
        targetLen = modFile->len();
        // Call libbps directly with a NULL progress callback and empty metadata to avoid
        // Flips' stdout progress spam and implicit sibling .xml manifest loading.
        err = bps_create_delta(origFile, modFile, metadata, &patchmem, NULL, NULL, false);
        delete modFile;
        delete origFile;
    } else {
        filemap *origMap = filemap::create(origPath);
        filemap *modMap = origMap ? filemap::create(modPath) : NULL;
        if (!origMap || !modMap) {
            delete modMap;
            delete origMap;
            return [MPPatchResult newMessage:@"Failed to create BPS patch: Couldn't read input file." isWarning:NO];
        }
        struct mem origMem = origMap->get();
        struct mem modMem = modMap->get();
        if (shouldRemoveHeader(origPath, origMem.len)) {
            origMem.ptr += 512;
            origMem.len -= 512;
        }
        if (shouldRemoveHeader(modPath, modMem.len)) {
            modMem.ptr += 512;
            modMem.len -= 512;
        }
        sourceLen = origMem.len;
        targetLen = modMem.len;
        err = bps_create_linear(origMem, modMem, metadata, &patchmem);
        delete modMap;
        delete origMap;
    }

    if (err != bps_ok && err != bps_identical) {
        bps_free(patchmem);
        return resultForCreateError(err, sourceLen, targetLen);
    }

    bool written = filewrite::write(outPath, patchmem);
    bps_free(patchmem);
    if (!written) {
        return [MPPatchResult newMessage:@"Failed to create BPS patch: Couldn't write patch file." isWarning:NO];
    }
    return resultForCreateError(err, sourceLen, targetLen);
}

} // namespace

@implementation BPSAdapter
+(MPPatchResult*)ApplyPatch:(NSString*)patch toFile:(NSString*)input andCreate:(NSString*)output ignoreChecksum:(BOOL)ignoreChecksum{
    MPFlipsValidationResult check = MPValidateBPSPatch([patch fileSystemRepresentation]);
    if (check == MPFlipsUnreadable) {
        return [MPPatchResult newMessage:@"Failed to apply BPS patch: Couldn't read input patch." isWarning:NO];
    } else if (check == MPFlipsTooBig) {
        return [MPPatchResult newMessage:@"Failed to apply BPS patch: These files are too big for this program to handle." isWarning:NO];
    } else if (check != MPFlipsValid) {
        return [MPPatchResult newMessage:@"Failed to apply BPS patch: This patch is broken and can't be used." isWarning:NO];
    }

    struct manifestinfo manifestinfo={false, false, NULL};
    errorinfo result = ApplyPatch([patch fileSystemRepresentation],
                                  [input fileSystemRepresentation], !ignoreChecksum,
                                  [output fileSystemRepresentation], &manifestinfo, NO);
    
    if(result.level != el_ok && result.level < el_notthis){
        return [MPPatchResult newMessage:[@"Warning: " stringByAppendingFormat:@"%s", result.description] isWarning:YES];
    }
    else if(result.level != el_ok){
        return [MPPatchResult newMessage:[@"Failed to apply BPS patch: " stringByAppendingFormat:@"%s", result.description] isWarning:NO];
    }
    return nil;
}

+(MPPatchResult*)CreatePatchLinear:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    return createBPS(orig, modify, output, NO);
}

+(MPPatchResult*)CreatePatchDelta:(NSString*)orig withMod:(NSString*)modify andCreate:(NSString*)output{
    return createBPS(orig, modify, output, YES);
}
@end
