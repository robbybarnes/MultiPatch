//
//  librup.c
//  Created by Paul Kratt on 12/1/18.
//
//  Based on the original PHP implementation of Ninja2 written by Derrick Sobodash in 2006.

#include "librup.h"
#include <string.h>
#include <stdbool.h>
#include <stdlib.h>
#include <unistd.h>
#include <limits.h>
#include <sys/stat.h>
#include "md5.h"
#include "MPProgress.h"

struct romPlusHeader{
    char* romData;
    long romDataSize;
    char* headerData;
    long headerDataSize;
};

long punpack(char* buffer, unsigned char length);
void smd_deint(char* romData);
struct romPlusHeader nes_read(char* infile);
struct romPlusHeader sfam_read(char* infile);
struct romPlusHeader n64_read(char* infile);
struct romPlusHeader gb_read(char* infile);
struct romPlusHeader sms_read(char* infile);
struct romPlusHeader mega_read(char* infile);
struct romPlusHeader pce_read(char* infile);
struct romPlusHeader lynx_read(char* infile);
static bool rebuild_unif(const char *infile, const unsigned char *data, size_t length);

static bool read_number(FILE *patch, long *value) {
    int count = fgetc(patch);
    unsigned char bytes[sizeof(long)];
    if (count < 0 || count > sizeof(bytes) || fread(bytes, 1, count, patch) != (size_t)count) return false;
    unsigned long result = 0;
    for (int i = count; i > 0; --i) result = (result << 8) | bytes[i - 1];
    if (result > LONG_MAX) return false;
    *value = (long)result;
    return true;
}

static bool file_hash(FILE *file, unsigned char hash[16]) {
    if (fseek(file, 0, SEEK_SET)) return false;
    MD5_CTX ctx;
    MD5_Init(&ctx);
    unsigned char bytes[16384];
    size_t n;
    while ((n = fread(bytes, 1, sizeof(bytes), file)) != 0) {
        if (!MPReportProgress(0, 0)) return false;
        MD5_Update(&ctx, bytes, (unsigned)n);
    }
    MD5_Final(hash, &ctx);
    return !ferror(file);
}

static int xor_record(FILE *patch, FILE *file) {
    long offset, length;
    struct stat patchInfo;
    if (fstat(fileno(patch), &patchInfo)) return RUP_IO_ERROR;
    if (!read_number(patch, &offset) || !read_number(patch, &length)) return RUP_BAD_PATCH;
    if (fseek(file, offset, SEEK_SET)) return RUP_BAD_PATCH;
    unsigned char diff[16384], original[sizeof(diff)];
    while (length > 0) {
        if (!MPReportProgress(ftello(patch), patchInfo.st_size)) return RUP_IO_ERROR;
        size_t n = length < (long)sizeof(diff) ? (size_t)length : sizeof(diff);
        if (fread(diff, 1, n, patch) != n) return RUP_BAD_PATCH;
        // The file was verified by MD5, so a short read means the edit lies beyond it.
        if (fread(original, 1, n, file) != n) return ferror(file) ? RUP_IO_ERROR : RUP_BAD_PATCH;
        if (fseek(file, -(long)n, SEEK_CUR)) return RUP_IO_ERROR;
        for (size_t i = 0; i < n; i++) original[i] ^= diff[i];
        if (fwrite(original, 1, n, file) != n || fseek(file, 0, SEEK_CUR)) return RUP_IO_ERROR;
        length -= (long)n;
    }
    return 0;
}

typedef struct romPlusHeader (*rom_reader)(char *);
static const rom_reader readers[] = {NULL, nes_read, NULL, sfam_read, n64_read, gb_read,
                                     sms_read, mega_read, pce_read, lynx_read};

static int apply_record(FILE *patch, const char *target, const char *scratch, int *next) {
    int nameLength = fgetc(patch);
    if (nameLength != 0) return RUP_BAD_PATCH;  // MultiPatch patches individual files.
    int type = fgetc(patch);
    long sourceSize, modifiedSize;
    unsigned char sourceHash[16], modifiedHash[16], actual[16];
    if (type == EOF || !read_number(patch, &sourceSize) || !read_number(patch, &modifiedSize) ||
        fread(sourceHash, 1, 16, patch) != 16 || fread(modifiedHash, 1, 16, patch) != 16) return RUP_BAD_PATCH;

    bool normalized = type < sizeof(readers) / sizeof(readers[0]) && readers[type];
    struct romPlusHeader rom = {0};
    FILE *file = NULL;
    int result = RUP_IO_ERROR;
    if (normalized) {
        rom = readers[type]((char *)target);
        if (!rom.romData || rom.romDataSize < 0) {
            result = RUP_WRONG_TARGET;
            goto done;
        }
        file = fopen(scratch, "w+b");
        if (!file || fwrite(rom.romData, 1, rom.romDataSize, file) != (size_t)rom.romDataSize) goto done;
        free(rom.romData);
        rom.romData = NULL;
    } else {
        file = fopen(target, "r+b");
    }
    if (!file || !file_hash(file, actual)) goto done;
    bool reverse = memcmp(actual, sourceHash, sizeof(actual)) != 0;
    if (reverse && memcmp(actual, modifiedHash, sizeof(actual))) {
        result = RUP_MD5_MISMATCH;
        goto done;
    }

    long oldSize = reverse ? modifiedSize : sourceSize;
    long newSize = reverse ? sourceSize : modifiedSize;
    bool unif = rom.headerDataSize == 4 && !memcmp(rom.headerData, "UNIF", 4);
    // A normalized patch has no bank layout for a resized UNIF container.
    if (unif && oldSize != newSize) {
        result = RUP_UNIF_RESIZE;
        goto done;
    }
    // The MD5 proves the contents, not the header's sizes. Sizes that disagree with the file would
    // let the patch place data or extend the output arbitrarily.
    struct stat info;
    if (fstat(fileno(file), &info)) goto done;
    if (info.st_size != oldSize) {
        result = RUP_BAD_PATCH;
        goto done;
    }
    for (;;) {
        *next = fgetc(patch);
        if (*next == 0 || *next == 1) break;
        if (*next == 2) {
            int edit = xor_record(patch, file);
            if (edit) { result = edit; goto done; }
        } else if (*next == 'M' || *next == 'A') {
            long length;
            if (!read_number(patch, &length)) { result = RUP_BAD_PATCH; goto done; }
            if (newSize > oldSize && fseek(file, oldSize, SEEK_SET)) goto done;
            unsigned char extra[16384];
            while (length > 0) {
                size_t n = length < (long)sizeof(extra) ? (size_t)length : sizeof(extra);
                if (fread(extra, 1, n, patch) != n) { result = RUP_BAD_PATCH; goto done; }
                if (newSize > oldSize) {
                    for (size_t i = 0; i < n; i++) extra[i] ^= 0xff;
                    if (fwrite(extra, 1, n, file) != n) goto done;
                }
                length -= (long)n;
            }
        } else {
            result = RUP_BAD_PATCH;
            goto done;
        }
    }
    // Overflow records supply every added byte, so only a shrinking edit truncates.
    if (fflush(file) || (newSize < oldSize && ftruncate(fileno(file), newSize)) || fstat(fileno(file), &info)) goto done;
    if (info.st_size != newSize) {
        result = RUP_BAD_PATCH;
        goto done;
    }
    if (!file_hash(file, actual)) goto done;
    if (memcmp(actual, reverse ? sourceHash : modifiedHash, sizeof(actual))) {
        result = RUP_BAD_PATCH;
        goto done;
    }
    if (rom.headerData) {
        rom.romData = malloc(newSize ? newSize : 1);
        if (!rom.romData || fseek(file, 0, SEEK_SET) || fread(rom.romData, 1, newSize, file) != (size_t)newSize) goto done;
        if (unif) {
            if (!rebuild_unif(target, (unsigned char *)rom.romData, newSize)) goto done;
            // Verify all banks in the actual container against the already hash-checked payload.
            struct romPlusHeader saved = nes_read((char *)target);
            bool matches = saved.romData && saved.romDataSize == newSize &&
                           !memcmp(saved.romData, rom.romData, newSize);
            free(saved.headerData);
            free(saved.romData);
            if (!matches) goto done;
        } else if (fseek(file, 0, SEEK_SET) ||
                   fwrite(rom.headerData, 1, rom.headerDataSize, file) != (size_t)rom.headerDataSize ||
                   fwrite(rom.romData, 1, newSize, file) != (size_t)newSize) goto done;
    }
    int closed = fclose(file);
    file = NULL;
    if (closed || (normalized && !unif && rename(scratch, target))) goto done;
    result = 0;
done:
    if (file) fclose(file);
    free(rom.romData);
    free(rom.headerData);
    return result;
}

int rup2_apply(const char *patchPath, const char *target, const char *scratch) {
    FILE *patch = fopen(patchPath, "rb");
    if (!patch) return RUP_UNREADABLE_FILE;
    char magic[6];
    int result = RUP_WRONG_FORMAT;
    if (fread(magic, 1, sizeof(magic), patch) == sizeof(magic) && !memcmp(magic, "NINJA2", 6)) {
        result = RUP_BAD_PATCH;
        if (fseek(patch, 2048, SEEK_SET) == 0) {
            int next = fgetc(patch);
            // A terminator alone does not identify or verify any ROM.
            while (next == 1) {
                result = apply_record(patch, target, scratch, &next);
                if (result) break;
            }
            if (!result && next != 0) result = RUP_BAD_PATCH;
        }
    }
    if (ferror(patch)) result = RUP_UNREADABLE_FILE;
    fclose(patch);
    return result;
}

long punpack(char* buffer, unsigned char length){
    long retval = 0;
    for(int i = length-1; i>=0; i--){
        retval = retval << 8;
        retval += ((unsigned char)buffer[i]);
    }
    return retval;
}

static void *read_bytes(FILE *file, long size) {
    if (size < 0) return NULL;
    void *data = malloc(size ? (size_t)size : 1);
    if (data && fread(data, 1, size, file) != (size_t)size) { free(data); return NULL; }
    return data;
}

struct romPlusHeader nes_read(char* infile){
    struct romPlusHeader retval = {0};
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    unsigned char localBuffer[32] = {0};
    if (fread(localBuffer, 1, 10, fd) != 10) { fclose(fd); return retval; }
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    fseek(fd, 0, SEEK_SET);
    
    // Check for an iNES header.
    if(localBuffer[0] == 'N' && localBuffer[1] == 'E' && localBuffer[2] == 'S'){
        retval.headerDataSize = 0x10;
        retval.headerData = read_bytes(fd, retval.headerDataSize);
        if (!retval.headerData) { fclose(fd); return retval; }
        retval.romDataSize = romSize - 0x10;
        retval.romData = read_bytes(fd, retval.romDataSize);
    }
    // Check for a Far Front East header.
    else if(localBuffer[8]==0xAA && localBuffer[9]==0xBB){
        retval.headerDataSize = 0x200;
        retval.headerData = read_bytes(fd, retval.headerDataSize);
        if (!retval.headerData) { fclose(fd); return retval; }
        retval.romDataSize = romSize - 0x200;
        retval.romData = read_bytes(fd, retval.romDataSize);
    }
    // Check for a UNIF format ROM
    else if(localBuffer[0] == 'U' && localBuffer[1] == 'N' && localBuffer[2] == 'I' && localBuffer[3] == 'F'){
        retval.headerDataSize = 4;
        retval.headerData = strdup("UNIF");
        retval.romData = malloc(romSize);
        if (!retval.headerData || !retval.romData || fseek(fd, 0x20, SEEK_SET)) goto failedNES;
        while (ftell(fd) < romSize) {
            if (fread(localBuffer, 1, 8, fd) != 8) goto failedNES;
            long size = punpack((char *)localBuffer + 4, 4);
            long position = ftell(fd);
            if (position < 0 || size > romSize - position) goto failedNES;
            bool bank = (!memcmp(localBuffer, "PRG", 3) || !memcmp(localBuffer, "CHR", 3)) &&
                ((localBuffer[3] >= '0' && localBuffer[3] <= '9') || (localBuffer[3] >= 'A' && localBuffer[3] <= 'F'));
            if (bank) {
                if (fread(retval.romData + retval.romDataSize, 1, size, fd) != (size_t)size) goto failedNES;
                retval.romDataSize += size;
            } else if (fseek(fd, size, SEEK_CUR)) goto failedNES;
        }
    }
    else{
        //FAILED!!!
        retval.headerData = NULL;
        retval.romData = NULL;
        retval.headerDataSize = 0;
        retval.romDataSize = 0;
    }
    fclose(fd);
    return retval;
failedNES:
    fclose(fd);
    free(retval.headerData);
    free(retval.romData);
    return (struct romPlusHeader){0};
}

static bool rebuild_unif(const char *infile, const unsigned char *data, size_t length) {
    FILE *file = fopen(infile, "r+b");
    if (!file) return false;
    unsigned char chunk[8];
    size_t used = 0;
    bool ok = fseek(file, 0x20, SEEK_SET) == 0;
    while (ok && used < length) {
        if (fread(chunk, 1, sizeof(chunk), file) != sizeof(chunk)) { ok = false; break; }
        long size = punpack((char *)chunk + 4, 4);
        bool bank = (!memcmp(chunk, "PRG", 3) || !memcmp(chunk, "CHR", 3)) &&
                    ((chunk[3] >= '0' && chunk[3] <= '9') || (chunk[3] >= 'A' && chunk[3] <= 'F'));
        if (bank) {
            ok = (size_t)size <= length - used && !fseek(file, 0, SEEK_CUR) &&
                 fwrite(data + used, 1, size, file) == (size_t)size && !fseek(file, 0, SEEK_CUR);
            used += size;
        } else {
            ok = fseek(file, size, SEEK_CUR) == 0;
        }
    }
    if (fclose(file)) ok = false;
    return ok && used == length;
}

#define SNES_HEADER 0x200
#define KBYTE 0x400

struct romPlusHeader sfam_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    //Intialize defaults in case of no header
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    char* fddump;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    fseek(fd, 0, SEEK_SET);
    fddump = read_bytes(fd, romSize);
    fclose(fd);
    if (!fddump || romSize < 0x8000) { free(fddump); return retval; }
    
    // "SUPERUFO"
    char ufotest[8];
    memcpy(ufotest, fddump+0x8, 8);
    // "GAME DOCTOR SF 3"
    char gd3test[0x10];
    memcpy(gd3test, fddump, 0x10);
    
    if(strncmp((const char*)(fddump+0x1e8), "NSRT", 4) == 0){
        retval.headerDataSize = SNES_HEADER;
        retval.headerData = malloc(SNES_HEADER);
        if (!retval.headerData) { free(fddump); return retval; }
        memcpy(retval.headerData, fddump, SNES_HEADER);
    }
    if(romSize % (32 * KBYTE) != 0){
        //Remove header
        romSize = romSize - SNES_HEADER;
        char *tempDump = malloc(romSize);
        if (!tempDump) { free(fddump); return retval; }
        memcpy(tempDump, fddump + SNES_HEADER, romSize);
        free(fddump);
        fddump = tempDump;
    }
    if (romSize < 0x8000) { free(fddump); return retval; }
    long inverse = punpack((fddump+0x7fdc), 2);
    long checksum = punpack((fddump+0x7fde), 2);
    int romstate = fddump[0x7fd5] % 0x10;
    
    if((inverse + checksum) == 0xFFFF && (romstate % 2) == 0){
        //Type loROM detected
        retval.romData = fddump;
        retval.romDataSize = romSize;
        return retval;
    }
    else if(inverse + checksum == 0xFFFF && (romstate % 2) != 0){
        short chart_20mbit[] = {
                              1,   3,   5,   7,   9,  11,  13,  15,  17,  19,  21,  23,  25,  27,  29,
                              31,  33,  35,  37,  39,  41,  43,  45,  47,  49,  51,  53,  55,  57,  59,
                              61,  63,  65,  67,  69,  71,  73,  75,  77,  79,  64,  66,  68,  70,  72,
                              74,  76,  78,  32,  34,  36,  38,  40,  42,  44,  46,  48,  50,  52,  54,
                              56,  58,  60,  62,   0,   2,   4,   6,   8,  10,  12,  14,  16,  18,  20,
                              22,  24,  26,  28,  30
        };
        short chart_24mbit[] = {
                              1,   3,   5,   7,   9,  11,  13,  15,  17,  19,  21,  23,  25,  27,  29,
                              31,  33,  35,  37,  39,  41,  43,  45,  47,  49,  51,  53,  55,  57,  59,
                              61,  63,  65,  67,  69,  71,  73,  75,  77,  79,  81,  83,  85,  87,  89,
                              91,  93,  95,  64,  66,  68,  70,  72,  74,  76,  78,  80,  82,  84,  86,
                              88,  90,  92,  94,   0,   2,   4,   6,   8,  10,  12,  14,  16,  18,  20,
                              22,  24,  26,  28,  30,  32,  34,  36,  38,  40,  42,  44,  46,  48,  50,
                              52,  54,  56,  58,  60,  62
        };
        short chart_48mbit[] = {
                              129, 131, 133, 135, 137, 139, 141, 143, 145, 147, 149, 151, 153, 155, 157,
                              159, 161, 163, 165, 167, 169, 171, 173, 175, 177, 179, 181, 183, 185, 187,
                              189, 191, 128, 130, 132, 134, 136, 138, 140, 142, 144, 146, 148, 150, 152,
                              154, 156, 158, 160, 162, 164, 166, 168, 170, 172, 174, 176, 178, 180, 182,
                              184, 186, 188, 190,   1,   3,   5,   7,   9,  11,  13,  15,  17,  19,  21,
                              23,  25,  27,  29,  31,  33,  35,  37,  39,  41,  43,  45,  47,  49,  51,
                              53,  55,  57,  59,  61,  63,  65,  67,  69,  71,  73,  75,  77,  79,  81,
                              83,  85,  87,  89,  91,  93,  95,  97,  99, 101, 103, 105, 107, 109, 111,
                              113, 115, 117, 119, 121, 123, 125, 127,   0,   2,   4,   6,   8,  10,  12,
                              14,  16,  18,  20,  22,  24,  26,  28,  30,  32,  34,  36,  38,  40,  42,
                              44,  46,  48,  50,  52,  54,  56,  58,  60,  62,  64,  66,  68,  70,  72,
                              74,  76,  78,  80,  82,  84,  86,  88,  90,  92,  94,  96,  98, 100, 102,
                              104, 106, 108, 110, 112, 114, 116, 118, 120, 122, 124, 126
        };
        if(romSize == 512 * KBYTE * 5 && strncmp(ufotest, "SUPERUFO", 8) != 0){
            char* deinterleave = malloc(romSize);
            if (!deinterleave) { free(fddump); return retval; }
            for(int i=0; i<0x50; i++){
                int chunkSrc =  i * 32 * KBYTE;
                int chunkDst = chart_20mbit[i]*(32*KBYTE);
                memcpy(deinterleave + chunkDst, fddump + chunkSrc, 32*KBYTE);
            }
            free(fddump);
            retval.romData = deinterleave;
            retval.romDataSize = romSize;
            return retval;
        }
        else if(romSize == 512 * KBYTE * 6 && strncmp(ufotest, "SUPERUFO", 8) != 0){
            char* deinterleave = malloc(romSize);
            if (!deinterleave) { free(fddump); return retval; }
            for(int i=0; i<0x60; i++){
                int chunkSrc =  i * 32 * KBYTE;
                int chunkDst = chart_24mbit[i]*(32*KBYTE);
                memcpy(deinterleave + chunkDst, fddump + chunkSrc, 32*KBYTE);
            }
            free(fddump);
            retval.romData = deinterleave;
            retval.romDataSize = romSize;
            return retval;
        }
        else if(romSize == 512 * KBYTE * 12 && strncmp(ufotest, "SUPERUFO", 8) != 0){
            char* deinterleave = malloc(romSize);
            if (!deinterleave) { free(fddump); return retval; }
            for(int i=0; i<0xC0; i++){
                int chunkSrc =  i * 32 * KBYTE;
                int chunkDst = chart_48mbit[i]*(32*KBYTE);
                memcpy(deinterleave + chunkDst, fddump + chunkSrc, 32*KBYTE);
            }
            free(fddump);
            retval.romData = deinterleave;
            retval.romDataSize = romSize;
            return retval;
        }
        else{
            size_t chunks = (size_t)romSize / (32 * KBYTE);
            char* deinterleave = calloc(1, (size_t)romSize);
            if (!deinterleave) { free(fddump); return retval; }
            for(size_t i=0; i<chunks/2; i++){
                size_t chunkSrc = (i + (chunks/2)) * 32 * KBYTE;
                size_t chunkDst = (i*2) * 32 * KBYTE;
                memcpy(deinterleave + chunkDst, fddump + chunkSrc, 32*KBYTE);
                chunkSrc = i * 32 * KBYTE;
                chunkDst = ((i*2)+1) * 32 * KBYTE;
                memcpy(deinterleave + chunkDst, fddump + chunkSrc, 32*KBYTE);
            }
            size_t copied = (chunks / 2) * 2 * 32 * KBYTE;
            if ((size_t)romSize > copied) {
                memcpy(deinterleave + copied, fddump + copied, (size_t)romSize - copied);
            }
            free(fddump);
            retval.romData = deinterleave;
            retval.romDataSize = romSize;
            return retval;
        }
    }
    if (romSize < 0x10000) { free(fddump); return retval; }
    inverse = punpack((fddump+0xffdc), 2);
    checksum = punpack((fddump+0xffde), 2);
    romstate = fddump[0xffd5] % 0x10;
    if(inverse + checksum == 0xFFFF && romstate % 2 != 0){
        //ROM type HiROM deinterleaved detected
        retval.romData = fddump;
        retval.romDataSize = romSize;
        return retval;
    }
    else if(romstate % 2 != 0){
        //ROM type unknown
        retval.romData = fddump;
        retval.romDataSize = romSize;
        return retval;
    }
    free(fddump);
    return retval;
}

struct romPlusHeader n64_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    //No header on N64
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    fseek(fd, 0, SEEK_SET);
    unsigned char* romData = read_bytes(fd, romSize);
    fclose(fd);
    if(romData && romSize >= 4 && !(romSize % 2) && romData[0]==0x37 && romData[1]==0x80 && romData[2]==0x40 && romData[3]==0x12){
        //Interleaved - Well, they call it interleaved but it's really just byte swapped.
        unsigned char temp;
        for(long i = 0; i < romSize; i+=2){
            temp = romData[i];
            romData[i] = romData[i+1];
            romData[i+1] = temp;
        }
    }
    retval.romData = (char*)romData;
    retval.romDataSize = romSize;
    return retval;
}

struct romPlusHeader gb_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    fseek(fd, 0, SEEK_SET);
    // Test for an 0x200 SmartCard header
    if(romSize >= 0x200 && (romSize % 0x4000) != 0){
        fseek(fd, 0x200, SEEK_SET);
        romSize -= 0x200;
    }
    unsigned char* romData = read_bytes(fd, romSize);
    fclose(fd);
    retval.romData = (char*)romData;
    retval.romDataSize = romSize;
    //Note: omitted file type check because we don't need it for patching since MD5 is checked.
    return retval;
}

struct romPlusHeader sms_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    char sega[4] = {0};
    bool isBin = romSize >= 0x7ff8 && fseek(fd, 0x7ff4, SEEK_SET) == 0 &&
                 fread(sega, 1, 4, fd) == 4 && strncmp(sega, "SEGA", 4) == 0;
    //Test if the file is in BIN format
    if(!isBin && romSize >= 0x200){
        //Not BIN. Check for SMD
        if(fseek(fd, 0x8, SEEK_SET) == 0 && fread(sega, 1, 2, fd) == 2 &&
           (unsigned char)(sega[0]) == 0xAA && (unsigned char)(sega[1]) == 0xBB){
            //This is SMD
            fseek(fd, 0x200, SEEK_SET);
            romSize -= 0x200;
            retval.romDataSize = romSize;
            retval.romData = read_bytes(fd, romSize);
            fclose(fd);
            if (!retval.romData) return retval;
            size_t num_blocks = (size_t)romSize / (16*KBYTE);
            for(size_t i = 0; i < num_blocks; i++){
                smd_deint(retval.romData+(i*16*KBYTE));
            }
            return retval;
        }
    }
    //Not SMD, just read it as binary
    fseek(fd, 0, SEEK_SET);
    unsigned char* romData = read_bytes(fd, romSize);
    fclose(fd);
    retval.romData = (char*)romData;
    retval.romDataSize = romSize;
    return retval;
}

void smd_deint(char* romData){
    int low = 1;
    int high = 0;
    char chunk[16*KBYTE];
    memcpy(chunk, romData, 16*KBYTE);
    for(int i = 0; i < 8 * KBYTE; i++){
        romData[low] = chunk[((8*KBYTE) + i)];
        romData[high] = chunk[i];
        low += 2;
        high += 2;
    }
}

struct romPlusHeader mega_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    char sega[4] = {0};
    bool isBin = romSize >= 0x104 && fseek(fd, 0x100, SEEK_SET) == 0 &&
                 fread(sega, 1, 4, fd) == 4 && strncmp(sega, "SEGA", 4) == 0;
    //Test if the file is in BIN format
    if(!isBin && romSize >= 0x200){
        //Not BIN. Check for SMD
        if(fseek(fd, 0x8, SEEK_SET) == 0 && fread(sega, 1, 2, fd) == 2 &&
           (unsigned char)(sega[0]) == 0xAA && (unsigned char)(sega[1]) == 0xBB){
            //This is SMD
            fseek(fd, 0x200, SEEK_SET);
            romSize -= 0x200;
            retval.romDataSize = romSize;
            retval.romData = read_bytes(fd, romSize);
            fclose(fd);
            if (!retval.romData) return retval;
            size_t num_blocks = (size_t)romSize / (16*KBYTE);
            for(size_t i = 0; i < num_blocks; i++){
                smd_deint(retval.romData+(i*16*KBYTE));
            }
            return retval;
        }
    }
    //Not SMD, just read it as binary
    fseek(fd, 0, SEEK_SET);
    unsigned char* romData = read_bytes(fd, romSize);
    fclose(fd);
    retval.romData = (char*)romData;
    retval.romDataSize = romSize;
    return retval;
}

struct romPlusHeader pce_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    fseek(fd, 0, SEEK_SET);
    // Test for an 0x200 SmartCard header
    if(romSize >= 0x200 && (romSize % 0x1000) != 0){
        fseek(fd, 0x200, SEEK_SET);
        romSize -= 0x200;
    }
    unsigned char* romData = read_bytes(fd, romSize);
    fclose(fd);
    retval.romData = (char*)romData;
    retval.romDataSize = romSize;
    return retval;
}

struct romPlusHeader lynx_read(char* infile){
    struct romPlusHeader retval = {0};
    retval.headerData = NULL;
    retval.headerDataSize = 0;
    long romSize;
    FILE* fd = fopen(infile, "rb");
    if (!fd) return retval;
    fseek(fd, 0, SEEK_END);
    romSize = ftell(fd);
    fseek(fd, 0, SEEK_SET);
    char lynx[4] = {0};
    bool hasHeader = romSize >= 0x40 && fread(lynx, 1, 4, fd) == 4 && strncmp(lynx, "LYNX", 4) == 0;
    fseek(fd, 0, SEEK_SET);
    //Check for a LYNX header
    if(hasHeader){
        retval.headerDataSize = 0x40;
        retval.headerData = read_bytes(fd, 0x40);
        if (!retval.headerData) { fclose(fd); return retval; }
        romSize -= 0x40;
    }
    unsigned char* romData = read_bytes(fd, romSize);
    fclose(fd);
    retval.romData = (char*)romData;
    retval.romDataSize = romSize;
    return retval;
}
