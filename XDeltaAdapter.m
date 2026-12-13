#import "XDeltaAdapter.h"
#import "MPProgress.h"
#include "xdelta3.h"
#include <errno.h>
#include <stdlib.h>
#include <sys/stat.h>

// Supply one block at a time to XDelta. A short read is EOF only if ferror is clear.
static int transform(BOOL encode, BOOL ignoreChecksum, FILE *input, FILE *base, FILE *output,
                     NSString **detailOut, BOOL *allVerified) {
    // Use realistic window and source block sizes (powers of two required by xdelta3) instead of
    // XD3_ALLOCSIZE (16 KiB), so encoding finds cross-window matches and decoding avoids excessive seeks.
    const size_t inputSize = encode ? (1U << 22) : (1U << 18); // 4 MiB encode / 256 KiB decode
    const size_t baseSize = 1U << 20;                          // 1 MiB source block
    uint8_t *inputBlock = malloc(inputSize);
    uint8_t *baseBlock = malloc(baseSize);
    if (!inputBlock || !baseBlock) {
        free(inputBlock);
        free(baseBlock);
        return ENOMEM;
    }

    xd3_stream stream = {0};
    xd3_source source = {0};
    xd3_config config;
    xd3_init_config(&config, XD3_ADLER32 | (ignoreChecksum ? XD3_ADLER32_NOVER : 0));
    config.winsize = inputSize;
    int result = xd3_config_stream(&stream, &config);
    if (result) {
        free(inputBlock);
        free(baseBlock);
        return result;
    }

    struct stat baseStat;
    BOOL haveBaseSize = fstat(fileno(base), &baseStat) == 0 && S_ISREG(baseStat.st_mode) && baseStat.st_size >= 0;
    source.blksize = baseSize;
    source.max_winsize = encode ? (1U << 25) : baseSize; // 32 MiB source window on encode
    source.curblk = baseBlock;
    source.onblk = (usize_t)fread(baseBlock, 1, baseSize, base);
    if (ferror(base)) {
        result = EIO;
    } else if (haveBaseSize) {
        result = xd3_set_source_and_size(&stream, &source, (xoff_t)baseStat.st_size);
    } else {
        result = xd3_set_source(&stream, &source);
    }

    struct stat inputStat;
    off_t inputLength = fstat(fileno(input), &inputStat) ? 0 : inputStat.st_size;
    BOOL sawHeader = NO;
    while (!result) {
        size_t count = fread(inputBlock, 1, inputSize, input);
        if (ferror(input)) { result = EIO; break; }
        if (count < inputSize) xd3_set_flags(&stream, stream.flags | XD3_FLUSH);
        xd3_avail_input(&stream, inputBlock, (usize_t)count);
        int state;
        do {
            if (!MPReportProgress(stream.total_in, inputLength)) { result = ECANCELED; break; }
            state = encode ? xd3_encode_input(&stream) : xd3_decode_input(&stream);
            switch (state) {
                case XD3_OUTPUT:
                    if (fwrite(stream.next_out, 1, stream.avail_out, output) != stream.avail_out) result = EIO;
                    xd3_consume_output(&stream);
                    break;
                case XD3_GETSRCBLK:
                    if (source.getblkno > INT64_MAX / baseSize) { result = XD3_INVALID_INPUT; break; }
                    if (fseeko(base, (off_t)(source.getblkno * baseSize), SEEK_SET)) { result = EIO; break; }
                    source.onblk = (usize_t)fread(baseBlock, 1, baseSize, base);
                    if (ferror(base)) result = EIO;
                    source.curblkno = source.getblkno;
                    break;
                case XD3_GOTHEADER:
                case XD3_WINSTART:
                    if (state == XD3_GOTHEADER) sawHeader = YES;
                    // VCD_ADLER32 is private to xdelta3.c. Each window can omit it independently.
                    if (!(stream.dec_win_ind & (1U << 2))) *allVerified = NO;
                    break;
                case XD3_WINFINISH: case XD3_INPUT:
                    break;
                default: result = state; break;
            }
        } while (!result && state != XD3_INPUT);
        if (count < inputSize) break;
    }
    if (!encode && !sawHeader && !result) result = XD3_INVALID_INPUT;
    if (!result) result = xd3_close_stream(&stream);
    if (result && detailOut && stream.msg && stream.msg[0] != '\0') {
        *detailOut = [NSString stringWithUTF8String:stream.msg];
    }
    if (result) xd3_abort_stream(&stream);
    xd3_free_stream(&stream);
    free(inputBlock);
    free(baseBlock);
    return result;
}

static MPPatchResult *run(BOOL encode, BOOL ignore, NSString *inputPath, NSString *basePath, NSString *dest) {
    FILE *input = fopen(inputPath.fileSystemRepresentation, "rb");
    FILE *base = fopen(basePath.fileSystemRepresentation, "rb");
    FILE *out = fopen(dest.fileSystemRepresentation, "wb");
    NSString *detail = nil;
    BOOL allVerified = YES;
    int code = input && base && out ? transform(encode, ignore, input, base, out, &detail, &allVerified) : EIO;
    if (out && fclose(out)) code = EIO;
    if (base) fclose(base);
    if (input) fclose(input);
    if (code == XD3_INVALID_INPUT) {
        NSString *msg = detail.length
            ? [NSString stringWithFormat:@"The patch is incomplete, invalid, or intended for another file (%@).", detail]
            : @"The patch is incomplete, invalid, or intended for another file.";
        return [MPPatchResult newMessage:msg isWarning:NO];
    }
    if (code) {
        NSString *msg = detail.length
            ? [NSString stringWithFormat:@"XDelta %@ failed: %@ (%d).", encode ? @"encode" : @"decode", detail, code]
            : [NSString stringWithFormat:@"XDelta %@ failed (%d).", encode ? @"encode" : @"decode", code];
        return [MPPatchResult newMessage:msg isWarning:NO];
    }
    if (encode) return nil;
    MPPatchResult *result = ignore ? [MPPatchResult newMessage:@"XDelta checksum verification was disabled." isWarning:YES]
                                  : [MPPatchResult success];
    if (!ignore) result.verification = allVerified ? @"Verified the Adler-32 checksum of every output window."
                                                  : @"Unverified output. Some or all windows lack checksums.";
    return result;
}

@implementation XDeltaAdapter
+ (MPPatchResult *)ApplyPatch:(NSString *)patch toFile:(NSString *)input andCreate:(NSString *)output ignoreChecksum:(BOOL)ignore {
    return run(NO, ignore, patch, input, output);
}

+ (MPPatchResult *)CreatePatch:(NSString *)orig withMod:(NSString *)modified andCreate:(NSString *)output {
    return run(YES, NO, modified, orig, output);
}
@end
