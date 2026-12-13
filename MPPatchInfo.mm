#import "MPPatchInfo.h"
#import "MPPatchEngine.h"
#include <libkern/OSByteOrder.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include "adapters/MPFlipsValidate.h"

static NSString *byteCount(uint64_t count) {
    return [NSString stringWithFormat:@"%@ bytes", [NSNumberFormatter localizedStringFromNumber:@(count)
        numberStyle:NSNumberFormatterDecimalStyle]];
}

static NSString *hexBytes(const uint8_t *bytes, size_t count, bool littleEndian = false) {
    NSMutableString *str = [NSMutableString string];
    for (size_t i = 0; i < count; ++i)
        [str appendFormat:@"%02X", bytes[littleEndian ? count - i - 1 : i]];
    return str;
}

static NSString *plainText(const uint8_t *bytes, size_t count) {
    count = MIN(count, 512);
    NSString *text = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    if (!text) return @"";
    NSArray *parts = [text componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet];
    return [[parts componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

static bool rupSize(const uint8_t *&ptr, const uint8_t *end, uint64_t &value) {
    if (ptr >= end) return false;
    size_t count = *ptr++;
    if (count > 8 || count > (size_t)(end - ptr)) return false;
    value = 0;
    for (size_t i = 0; i < count; ++i) value |= (uint64_t)*ptr++ << (8 * i);
    return true;
}

@implementation MPPatchInfo
+ (NSArray<NSArray<NSString *> *> *)rowsForURL:(NSURL *)url {
    PatchFormat format = [MPPatchEngine detectPatchAtPath:url.path];
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return @[];
    uint8_t header[4096], footer[12];
    struct stat info;
    ssize_t n = -1;
    bool hasFooter = false;
    if (!fstat(fd, &info) && S_ISREG(info.st_mode)) {
        n = pread(fd, header, sizeof(header), 0);
        hasFooter = info.st_size >= 12 && pread(fd, footer, 12, info.st_size - 12) == 12;
    }
    close(fd);
    if (n < 0) return @[];
    NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
        @[@"Format", [MPPatchEngine detectedNameForFormat:format]],
        @[@"Patch size", byteCount(info.st_size)]
    ]];
    const uint8_t *end = header + n;
    NSString *description = nil;
    if ((format == BPSDELTA || format == UPSPAT) && n >= 6 && hasFooter && info.st_size >= 18) {
        const uint8_t *p = header + 4;
        end = header + MIN(n, info.st_size - 12);
        size_t source, target, meta;
        if (mp_flips_decode_varint(p, end, source) && mp_flips_decode_varint(p, end, target)) {
            [rows addObject:@[@"Source size", byteCount(source)]];
            [rows addObject:@[@"Output size", byteCount(target)]];
            if (format == BPSDELTA && mp_flips_decode_varint(p, end, meta) && meta &&
                meta <= (uint64_t)(info.st_size - 12 - (p - header))) {
                description = plainText(p, MIN(meta, (size_t)(end - p)));
            }
        }
        [rows addObject:@[@"Source CRC32", hexBytes(footer, 4, true)]];
        [rows addObject:@[@"Output CRC32", hexBytes(footer + 4, 4, true)]];
        [rows addObject:@[@"Patch CRC32", hexBytes(footer + 8, 4, true)]];
    } else if (format == PPFPAT && n >= 56) {
        [rows addObject:@[@"PPF version", [NSString stringWithFormat:@"%c.%c", header[3], header[4]]]];
        description = plainText(header + 6, 50);
        if (header[3] == '2' && n >= 60) {
            [rows addObject:@[@"Source size", byteCount(OSReadLittleInt32(header, 56))]];
        }
        BOOL block = header[3] == '2' || (header[3] == '3' && n >= 60 && header[57]);
        [rows addObject:@[@"Source check", block ? @"1 KiB validation block" : @"None"]];
    } else if (format == BSDIFFPAT && n >= 32) {
        uint64_t size = OSReadLittleInt64(header, 24);
        if (size <= INT64_MAX) [rows addObject:@[@"Output size", byteCount(size)]];
        [rows addObject:@[@"File checksum", @"None"]];
    } else if (format == RUPPAT && n >= 2051 && header[2048] == 1 && header[2049] == 0) {
        const uint8_t *p = header + 2051;
        uint64_t source, target;
        if (rupSize(p, end, source) && rupSize(p, end, target) && end - p >= 32) {
            [rows addObject:@[@"Source size", byteCount(source)]];
            [rows addObject:@[@"Output size", byteCount(target)]];
            [rows addObject:@[@"Source MD5", hexBytes(p, 16)]];
            [rows addObject:@[@"Output MD5", hexBytes(p + 16, 16)]];
            [rows addObject:@[@"Scope", @"First normalized file, forward direction"]];
        }
    } else if (format == XDELTAPAT && n > 5) {
        [rows addObject:@[@"Verification", @"Adler-32 per window when present"]];
        // VCDIFF optional application header, following the secondary compressor ID.
        if ((header[4] & 6) == 4) {
            const uint8_t *p = header + 5 + (header[4] & 1);
            size_t length = 0;
            while (p < end && length <= (SIZE_MAX >> 7)) {
                uint8_t next = *p++;
                length = (length << 7) | (next & 127);
                if (!(next & 128)) {
                    if (length <= (size_t)(end - p)) description = plainText(p, length);
                    break;
                }
            }
        }
    } else if (format == IPSPAT) {
        [rows addObject:@[@"File checksum", @"None"]];
    }
    if (description.length) [rows addObject:@[@"Description", description]];
    return rows;
}
@end
