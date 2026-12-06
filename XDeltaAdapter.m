#import "XDeltaAdapter.h"
#include "xdelta3.h"
#include <errno.h>

// Supply one block at a time to XDelta. A short read is EOF only if ferror is clear.
static int transform(BOOL encode, BOOL ignoreChecksum, FILE *input, FILE *base, FILE *output) {
    const size_t size = XD3_ALLOCSIZE;
    uint8_t inputBlock[XD3_ALLOCSIZE], baseBlock[XD3_ALLOCSIZE];
    xd3_stream stream = {0};
    xd3_source source = {0};
    xd3_config config;
    xd3_init_config(&config, XD3_ADLER32 | (ignoreChecksum ? XD3_ADLER32_NOVER : 0));
    config.winsize = size;
    int result = xd3_config_stream(&stream, &config);
    if (result) return result;
    source.blksize = size;
    source.curblk = baseBlock;
    source.onblk = (usize_t)fread(baseBlock, 1, size, base);
    result = ferror(base) ? EIO : xd3_set_source(&stream, &source);
    BOOL sawHeader = NO;
    while (!result) {
        size_t count = fread(inputBlock, 1, size, input);
        if (ferror(input)) { result = EIO; break; }
        if (count < size) xd3_set_flags(&stream, stream.flags | XD3_FLUSH);
        xd3_avail_input(&stream, inputBlock, (usize_t)count);
        int state;
        do {
            state = encode ? xd3_encode_input(&stream) : xd3_decode_input(&stream);
            switch (state) {
                case XD3_OUTPUT:
                    if (fwrite(stream.next_out, 1, stream.avail_out, output) != stream.avail_out) result = EIO;
                    xd3_consume_output(&stream);
                    break;
                case XD3_GETSRCBLK:
                    if (source.getblkno > INT64_MAX / size) { result = XD3_INVALID_INPUT; break; }
                    if (fseeko(base, (off_t)(source.getblkno * size), SEEK_SET)) { result = EIO; break; }
                    source.onblk = (usize_t)fread(baseBlock, 1, size, base);
                    if (ferror(base)) result = EIO;
                    source.curblkno = source.getblkno;
                    break;
                case XD3_GOTHEADER: sawHeader = YES; break;
                case XD3_WINSTART: case XD3_WINFINISH: case XD3_INPUT:
                    break;
                default: result = state; break;
            }
        } while (!result && state != XD3_INPUT);
        if (count < size) break;
    }
    if (!encode && !sawHeader && !result) result = XD3_INVALID_INPUT;
    if (!result) result = xd3_close_stream(&stream);
    if (result) xd3_abort_stream(&stream);
    xd3_free_stream(&stream);
    return result;
}

static MPPatchResult *run(BOOL encode, BOOL ignore, NSString *inputPath, NSString *basePath, NSString *dest) {
    FILE *input = fopen(inputPath.fileSystemRepresentation, "rb");
    FILE *base = fopen(basePath.fileSystemRepresentation, "rb");
    FILE *out = fopen(dest.fileSystemRepresentation, "wb");
    int code = input && base && out ? transform(encode, ignore, input, base, out) : EIO;
    if (out && fclose(out)) code = EIO;
    if (base) fclose(base);
    if (input) fclose(input);
    if (code == XD3_INVALID_INPUT) {
        return [MPPatchResult newMessage:@"The patch is incomplete, invalid, or intended for another file." isWarning:NO];
    }
    if (code) {
        return [MPPatchResult newMessage:[NSString stringWithFormat:@"XDelta %@ failed (%d).", encode ? @"encode" : @"decode", code] isWarning:NO];
    }
    if (ignore) return [MPPatchResult newMessage:@"XDelta checksum verification was disabled." isWarning:YES];
    return nil;
}

@implementation XDeltaAdapter
+ (MPPatchResult *)ApplyPatch:(NSString *)patch toFile:(NSString *)input andCreate:(NSString *)output ignoreChecksum:(BOOL)ignore {
    return run(NO, ignore, patch, input, output);
}

+ (MPPatchResult *)CreatePatch:(NSString *)orig withMod:(NSString *)modified andCreate:(NSString *)output {
    return run(YES, NO, modified, orig, output);
}
@end
