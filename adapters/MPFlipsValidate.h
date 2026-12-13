//
//  MPFlipsValidate.h
//  MultiPatch
//
//  Bounds-checked pre-validation for BPS and UPS patch streams before passing
//  them to Flips.
//

#ifndef MPFlipsValidate_h
#define MPFlipsValidate_h

#include "MPFlipsLimits.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

enum MPFlipsValidationResult {
    MPFlipsValid = 0,
    MPFlipsUnreadable,
    MPFlipsBroken,
    MPFlipsTooBig,
};

static inline bool mp_flips_read_all(const char *path, uint8_t **outBuf, size_t *outLen,
                                     MPFlipsValidationResult *outStatus) {
    *outBuf = NULL;
    *outLen = 0;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        *outStatus = MPFlipsUnreadable;
        return false;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 0) {
        close(fd);
        *outStatus = MPFlipsUnreadable;
        return false;
    }
    if ((uint64_t)st.st_size > MPFlipsMaxPatchBytes) {
        close(fd);
        *outStatus = MPFlipsTooBig;
        return false;
    }
    size_t len = (size_t)st.st_size;
    uint8_t *buf = (uint8_t *)malloc(len ? len : 1);
    if (!buf) {
        close(fd);
        *outStatus = MPFlipsTooBig;
        return false;
    }
    size_t offset = 0;
    while (offset < len) {
        size_t rem = len - offset;
        ssize_t got = read(fd, buf + offset, rem > INT_MAX ? INT_MAX : rem);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) {
            free(buf);
            close(fd);
            *outStatus = MPFlipsUnreadable;
            return false;
        }
        offset += (size_t)got;
    }
    close(fd);
    *outBuf = buf;
    *outLen = len;
    *outStatus = MPFlipsValid;
    return true;
}

static inline bool mp_flips_decode_varint(const uint8_t *&ptr, const uint8_t *end, size_t &out) {
    out = 0;
    unsigned int shift = 0;
    while (ptr < end) {
        uint8_t next = *ptr++;
        size_t add = (size_t)(next & 0x7F);
        if (shift > 0) add += 1;
        if (shift >= sizeof(size_t) * 8) return false;
        if (add > (SIZE_MAX >> shift)) return false;
        add <<= shift;
        if (SIZE_MAX - out < add) return false;
        out += add;
        if (next & 0x80) return true;
        shift += 7;
    }
    return false;
}

static inline MPFlipsValidationResult MPValidateBPSBytes(const uint8_t *buf, size_t len) {
    if (len > MPFlipsMaxPatchBytes) return MPFlipsTooBig;
    if (len < 4 + 3 + 12 || memcmp(buf, "BPS1", 4) != 0) return MPFlipsBroken;

    const uint8_t *ptr = buf + 4;
    const uint8_t *end = buf + len - 12;
    size_t inlen = 0, outlen = 0, metalen = 0;
    if (!mp_flips_decode_varint(ptr, end, inlen) ||
        !mp_flips_decode_varint(ptr, end, outlen) ||
        !mp_flips_decode_varint(ptr, end, metalen)) {
        return MPFlipsBroken;
    }
    if (outlen > MPFlipsMaxOutputBytes) {
        return MPFlipsTooBig;
    }
    if (metalen > (size_t)(end - ptr)) return MPFlipsBroken;
    ptr += metalen;

    size_t outpos = 0, sourceCopy = 0, targetCopy = 0;
    while (ptr < end) {
        size_t instr = 0;
        if (!mp_flips_decode_varint(ptr, end, instr)) return MPFlipsBroken;
        size_t count = (instr >> 2) + 1;
        int action = (int)(instr & 3);
        if (count > outlen - outpos) return MPFlipsBroken;
        if (action == 0) { // SourceRead
            if (outpos > inlen || count > inlen - outpos) return MPFlipsBroken;
        } else if (action == 1) { // TargetRead
            if (count > (size_t)(end - ptr)) return MPFlipsBroken;
            ptr += count;
        } else if (action == 2 || action == 3) { // SourceCopy / TargetCopy
            size_t dist = 0;
            if (!mp_flips_decode_varint(ptr, end, dist)) return MPFlipsBroken;
            size_t &position = action == 2 ? sourceCopy : targetCopy;
            size_t delta = dist >> 1;
            if (dist & 1) {
                if (delta > position) return MPFlipsBroken;
                position -= delta;
            } else {
                if (delta > SIZE_MAX - position) return MPFlipsBroken;
                position += delta;
            }
            // TargetCopy may overlap bytes just generated, but must start in the existing output.
            if (action == 2 && (position > inlen || count > inlen - position)) return MPFlipsBroken;
            if (action == 3 && position >= outpos) return MPFlipsBroken;
            position += count;
        }
        outpos += count;
    }
    if (ptr != end || outpos != outlen) return MPFlipsBroken;
    return MPFlipsValid;
}

static inline MPFlipsValidationResult MPValidateBPSPatch(const char *patchPath) {
    uint8_t *buf = NULL;
    size_t len = 0;
    MPFlipsValidationResult status = MPFlipsValid;
    if (!mp_flips_read_all(patchPath, &buf, &len, &status)) return status;

    status = MPValidateBPSBytes(buf, len);
    free(buf);
    return status;
}

static inline MPFlipsValidationResult MPValidateUPSPatch(const char *patchPath) {
    uint8_t *buf = NULL;
    size_t len = 0;
    MPFlipsValidationResult status = MPFlipsValid;
    if (!mp_flips_read_all(patchPath, &buf, &len, &status)) return status;

    status = MPFlipsBroken;
    if (len < 4 + 2 + 12 || memcmp(buf, "UPS1", 4) != 0) goto done;

    {
        const uint8_t *ptr = buf + 4;
        const uint8_t *end = buf + len - 12;
        size_t inlen = 0, outlen = 0;
        if (!mp_flips_decode_varint(ptr, end, inlen) ||
            !mp_flips_decode_varint(ptr, end, outlen)) {
            goto done;
        }
        // Cap both sizes whichever one names the input. Flips decodes these numbers with 32-bit
        // shifts, so above this range its sizes stop matching the ones validated here.
        if (inlen > MPFlipsMaxOutputBytes || outlen > MPFlipsMaxOutputBytes) {
            status = MPFlipsTooBig;
            goto done;
        }
        // Flips steps through every skipped byte, even past the end of both files, so a few bytes
        // of patch could keep it busy for hours. No valid patch moves beyond the larger file; allow
        // one extra byte per patch byte for encoders that pad the final record.
        size_t budget = (inlen > outlen ? inlen : outlen) + len;
        while (ptr < end) {
            size_t skip = 0;
            if (!mp_flips_decode_varint(ptr, end, skip)) goto done;
            if (skip > budget) goto done;
            budget -= skip;
            uint8_t byte = 0;
            do {
                if (ptr >= end || budget == 0) goto done;
                byte = *ptr++;
                budget--;
            } while (byte != 0);
        }
        if (ptr != end) goto done;
        status = MPFlipsValid;
    }

done:
    free(buf);
    return status;
}

#endif /* MPFlipsValidate_h */
