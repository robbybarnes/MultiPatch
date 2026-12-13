//
//  BPSAdapter.mm
//  MultiPatch
//

#import "BPSAdapter.h"
#include "MPFlipsValidate.h"
#include "MPProgress.h"
#include <memory>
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
    if (err == bps_identical && sourceLen != targetLen) err = bps_ok;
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
            return [MPPatchResult newMessage:@"Failed to create BPS patch: BPS supports patches up to 256 MiB and targets up to 1 GiB. Try XDelta for larger files."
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
    std::unique_ptr<file> original(file::create(origPath)), modified(file::create(modPath));
    if (!original || !modified) return [MPPatchResult newMessage:@"Could not open the BPS inputs." isWarning:NO];
    bool stripSource = shouldRemoveHeader(origPath, original->len());
    bool stripTarget = shouldRemoveHeader(modPath, modified->len());
    bool headerChanged = stripSource != stripTarget;
    if (stripSource && stripTarget) {
        uint8_t a[512], b[512];
        if (!original->read(a, 0, sizeof(a)) || !modified->read(b, 0, sizeof(b)))
            return [MPPatchResult newMessage:@"Could not read the ROM headers." isWarning:NO];
        headerChanged = memcmp(a, b, sizeof(a)) != 0;
    }
    if (stripSource) original.reset(new MPHeaderStrippedFile(original.release()));
    if (stripTarget) modified.reset(new MPHeaderStrippedFile(modified.release()));
    size_t sourceLen = original->len(), targetLen = modified->len();
    if (targetLen > MPFlipsMaxOutputBytes)
        return resultForCreateError(bps_too_big, sourceLen, targetLen);

    // Delta's suffix sorter assumes at least one target byte. An empty BPS
    // target has no instructions, so the linear encoder produces its canonical form.
    if (delta && targetLen) {
        auto report = [](void *, size_t done, size_t total) { return MPReportProgress(done, total); };
        err = bps_create_delta(original.get(), modified.get(), metadata, &patchmem, report, NULL, false);
    } else {
        struct mem source = original->read(), target = modified->read();
        if (source.ptr && target.ptr) err = bps_create_linear(source, target, metadata, &patchmem);
        free(source.ptr);
        free(target.ptr);
    }

    if (err != bps_ok && err != bps_identical) {
        bps_free(patchmem);
        return resultForCreateError(err, sourceLen, targetLen);
    }

    MPFlipsValidationResult check = MPValidateBPSBytes(patchmem.ptr, patchmem.len);
    if (check != MPFlipsValid) {
        bps_free(patchmem);
        return resultForCreateError(check == MPFlipsTooBig ? bps_too_big : bps_broken, sourceLen, targetLen);
    }
    bool written = filewrite::write(outPath, patchmem);
    bps_free(patchmem);
    if (!written) {
        return [MPPatchResult newMessage:@"Failed to create BPS patch: Couldn't write patch file." isWarning:NO];
    }
    if (headerChanged) {
        return [MPPatchResult newMessage:@"Warning: BPS keeps the original copier header. Changes to the 512-byte header are omitted. Use XDelta to preserve every byte." isWarning:YES];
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
        return [MPPatchResult newMessage:@"Failed to apply BPS patch: BPS supports patches up to 256 MiB and targets up to 1 GiB. Try XDelta for larger files." isWarning:NO];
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
