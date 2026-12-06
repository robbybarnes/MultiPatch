#import "MPPatchEngine.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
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
    size_t signatureLength;
    BOOL canCreate;
} MPFormatInfo;

// The first matching encoder is the default for a CLI output extension.
static const MPFormatInfo formats[] = {
    { BPSDELTA, @"Delta BPS", @"bps", "BPS1", 4, YES },
    { BPSPAT, @"Linear BPS", @"bps", NULL, 0, YES },
    { IPSPAT, @"IPS", @"ips", "PATCH", 5, YES },
    { PPFPAT, @"PPF", @"ppf", "PPF", 3, YES },
    { XDELTAPAT, @"XDelta", @"delta xdelta dat", "\xD6\xC3\xC4\x00", 4, YES },
    { BSDIFFPAT, @"BSDiff", @"bdf bsdiff", "BSDIFF40", 8, YES },
    { UPSPAT, @"UPS", @"ups", "UPS1", 4, NO },
    { RUPPAT, @"Ninja 2 (RUP)", @"rup", "NINJA2", 6, NO },
};
#define MPFormatCount (sizeof(formats) / sizeof(formats[0]))

static const MPFormatInfo *infoForFormat(PatchFormat format) {
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        if (formats[i].format == format) return &formats[i];
    }
    return NULL;
}

static MPPatchResult *fileError(NSString *message) {
    return [MPPatchResult newMessage:message isWarning:NO];
}

// Appends the system's reason, such as "No space left on device", to an I/O failure. Call it before
// anything else can change errno.
static MPPatchResult *systemError(NSString *message) {
    return fileError([message stringByAppendingFormat:@" (%s)", strerror(errno)]);
}

// Writes the staged file to permanent storage before it replaces anything. This also surfaces
// write errors that a filesystem reports only when data is flushed.
static BOOL syncStagedOutput(int stageFD) {
    int fd = openat(stageFD, "output", O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NO;
    // F_FULLFSYNC also flushes the drive's cache. Fall back to fsync only where it is unsupported,
    // so a real write error is not masked by a second call.
    BOOL synced = fcntl(fd, F_FULLFSYNC) == 0 ||
                  ((errno == ENOTSUP || errno == ENOTTY || errno == EINVAL) && fsync(fd) == 0);
    int savedErrno = errno;
    BOOL closed = close(fd) == 0;
    if (!synced) errno = savedErrno;
    return synced && closed;
}

static BOOL sameFile(struct stat a, struct stat b) {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static int publishNewFile(int stageFD, int parentFD, const char *name) {
    if (renameatx_np(stageFD, "output", parentFD, name, RENAME_EXCL) == 0) return 0;
    if (errno != ENOTSUP && errno != EOPNOTSUPP) return -1;
    // linkat also publishes a complete file exclusively. Cleanup removes the staging link.
    if (linkat(stageFD, "output", parentFD, name, 0) == 0) return 0;
    if (errno != ENOTSUP && errno != EOPNOTSUPP) return -1;
    // Removable media (FAT32/ExFAT) supports neither RENAME_EXCL nor hard links.
    // Re-verify absence right before renaming so a concurrent file is not silently overwritten.
    struct stat check;
    if (fstatat(parentFD, name, &check, AT_SYMLINK_NOFOLLOW) == 0) {
        errno = EEXIST;
        return -1;
    }
    if (errno != ENOENT) return -1;
    return renameat(stageFD, "output", parentFD, name);
}

static MPPatchResult *writeOutput(NSString *first, NSString *second, NSString *destination,
                                  MPPatchResult *(^operation)(NSString *)) {
    struct stat inputA, inputB, existing;
    if (!first.length || !second.length || !destination.length || [destination hasSuffix:@"/"] ||
        stat(first.fileSystemRepresentation, &inputA) || !S_ISREG(inputA.st_mode) ||
        stat(second.fileSystemRepresentation, &inputB) || !S_ISREG(inputB.st_mode) ||
        access(first.fileSystemRepresentation, R_OK) || access(second.fileSystemRepresentation, R_OK)) {
        return fileError(@"Choose two readable input files and an output filename.");
    }

    NSString *parent = destination.stringByDeletingLastPathComponent;
    if (!parent.length) parent = @".";
    int parentFD = open(parent.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (parentFD < 0) return systemError(@"Cannot open the destination folder.");
    NSString *folder = [@".multipatch-" stringByAppendingString:NSUUID.UUID.UUIDString];
    NSString *filename = destination.lastPathComponent;
    const char *name = filename.fileSystemRepresentation;
    int stageFD = -1;
    BOOL createdStage = NO;
    @try {
        BOOL replacing = fstatat(parentFD, name, &existing, AT_SYMLINK_NOFOLLOW) == 0;
        if (replacing) {
            if (!S_ISREG(existing.st_mode) || sameFile(existing, inputA) || sameFile(existing, inputB)) {
                return fileError(@"Choose an output file distinct from both inputs. The output cannot be a link or directory.");
            }
            if (faccessat(parentFD, name, W_OK, 0)) return fileError(@"The existing output file is read-only.");
        } else if (errno != ENOENT) {
            return fileError(@"Cannot access the selected destination.");
        }

        if (mkdirat(parentFD, folder.fileSystemRepresentation, 0700)) {
            return systemError(@"Cannot create a temporary output folder beside the destination.");
        }
        createdStage = YES;
        stageFD = openat(parentFD, folder.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        char stagePath[PATH_MAX];
        if (stageFD < 0 || fcntl(stageFD, F_GETPATH, stagePath)) return fileError(@"Cannot open the temporary output folder.");
        NSString *absoluteStage = [NSFileManager.defaultManager stringWithFileSystemRepresentation:stagePath length:strlen(stagePath)];
        MPPatchResult *result = operation([absoluteStage stringByAppendingPathComponent:@"output"]);
        if (result && !result.IsWarning) return result;
        if (!syncStagedOutput(stageFD)) return systemError(@"Could not write the completed file to disk.");

        if (replacing) {
            struct stat current;
            if (fstatat(parentFD, name, &current, AT_SYMLINK_NOFOLLOW) || !sameFile(existing, current)) {
                return fileError(@"The destination changed during patching. Choose the output again.");
            }
            // Non-POSIX filesystems (ExFAT/FAT32/SMB) may reject chmod; still replace the destination.
            if (fchmodat(stageFD, "output", existing.st_mode & 0777, 0) &&
                errno != ENOTSUP && errno != EOPNOTSUPP && errno != EINVAL && errno != EPERM) {
                return systemError(@"Could not preserve destination permissions.");
            }
            if (renameat(stageFD, "output", parentFD, name)) {
                return systemError(@"Could not replace the destination with the completed file.");
            }
        } else if (publishNewFile(stageFD, parentFD, name)) {
            return systemError(@"Could not publish the completed file.");
        }
        return result;
    } @finally {
        if (stageFD >= 0) {
            unlinkat(stageFD, "output", 0);
            unlinkat(stageFD, "ninja.src", 0);
            close(stageFD);
        }
        if (createdStage) unlinkat(parentFD, folder.fileSystemRepresentation, AT_REMOVEDIR);
        close(parentFD);
    }
}

@implementation MPPatchEngine
+ (PatchFormat)detectPatchAtPath:(NSString *)path {
    if (!path.length) return UNKNOWNPAT;
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return UNKNOWNPAT;
    unsigned char header[8];
    struct stat metadata;
    ssize_t count = -1;
    if (fstat(fd, &metadata) == 0 && S_ISREG(metadata.st_mode)) {
        size_t total = 0;
        while (total < sizeof(header)) {
            ssize_t got = read(fd, header + total, sizeof(header) - total);
            if (got < 0 && errno == EINTR) continue;
            if (got <= 0) break;
            total += (size_t)got;
        }
        count = (ssize_t)total;
    }
    close(fd);
    if (count <= 0) return UNKNOWNPAT;
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        const MPFormatInfo *info = &formats[i];
        if (!info->signature || (size_t)count < info->signatureLength ||
            memcmp(header, info->signature, info->signatureLength)) continue;
        if (info->format == PPFPAT && (count < 4 || header[3] < '1' || header[3] > '3')) continue;
        return info->format;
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

+ (NSArray<NSString *> *)extensionsForFormat:(PatchFormat)format {
    const MPFormatInfo *info = infoForFormat(format);
    return info ? [info->extensions componentsSeparatedByString:@" "] : @[];
}

+ (MPPatchResult *)applyPatch:(NSString *)patch toFile:(NSString *)source output:(NSString *)output
               ignoreChecksum:(BOOL)ignoreChecksum {
    return writeOutput(patch, source, output, ^MPPatchResult *(NSString *staged) {
        switch ([self detectPatchAtPath:patch]) {
            case IPSPAT: return [IPSAdapter ApplyPatch:patch toFile:source andCreate:staged];
            case BPSDELTA: return [BPSAdapter ApplyPatch:patch toFile:source andCreate:staged ignoreChecksum:ignoreChecksum];
            case XDELTAPAT: return [XDeltaAdapter ApplyPatch:patch toFile:source andCreate:staged ignoreChecksum:ignoreChecksum];
            case BSDIFFPAT: return [BSdiffAdapter ApplyPatch:patch toFile:source andCreate:staged];
            case PPFPAT: return [PPFAdapter ApplyPatch:patch toFile:source andCreate:staged];
            case RUPPAT: return [RUPAdapter ApplyPatch:patch toFile:source andCreate:staged];
            case UPSPAT: return [UPSAdapter ApplyPatch:patch toFile:source andCreate:staged];
            default: return [MPPatchResult newMessage:@"Unrecognized or unreadable patch file." isWarning:NO];
        }
    });
}

+ (MPPatchResult *)createPatch:(PatchFormat)format original:(NSString *)source
                     modified:(NSString *)modified output:(NSString *)output {
    return writeOutput(source, modified, output, ^MPPatchResult *(NSString *staged) {
        switch (format) {
            case IPSPAT: return [IPSAdapter CreatePatch:source withMod:modified andCreate:staged];
            case BPSDELTA: return [BPSAdapter CreatePatchDelta:source withMod:modified andCreate:staged];
            case BPSPAT: return [BPSAdapter CreatePatchLinear:source withMod:modified andCreate:staged];
            case BSDIFFPAT: return [BSdiffAdapter CreatePatch:source withMod:modified andCreate:staged];
            case XDELTAPAT: return [XDeltaAdapter CreatePatch:source withMod:modified andCreate:staged];
            case PPFPAT: return [PPFAdapter CreatePatch:source withMod:modified andCreate:staged];
            default: return [MPPatchResult newMessage:@"Cannot create a patch in this format." isWarning:NO];
        }
    });
}
@end
