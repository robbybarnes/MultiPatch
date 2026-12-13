#import "MPPatchEngine.h"
#import "MPProgress.h"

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

@implementation MPPatchProgress
+ (instancetype)job {
    MPPatchProgress *progress = [[self alloc] initWithParent:nil userInfo:nil];
    progress.totalUnitCount = 1000;
    progress.cancellable = YES;
    return progress;
}
- (void)requestCancellation {
    @synchronized (self) {
        if (self.cancellable) [self cancel];
    }
}
@end

static MPPatchProgress *currentJob(void) {
    NSProgress *job = NSProgress.currentProgress;
    return [job isKindOfClass:MPPatchProgress.class] ? (MPPatchProgress *)job : nil;
}

bool MPReportProgress(uint64_t done, uint64_t total) {
    MPPatchProgress *job = currentJob();
    if (!job) return true;
    if (total) {
        int64_t units = (int64_t)(990.0 * MIN(done, total) / total);
        if (units > job.completedUnitCount) job.completedUnitCount = units;
    }
    return !job.cancelled;
}

typedef struct {
    PatchFormat format;
    NSString *name;
    NSString *extensions;
    const char *signature;
    size_t signatureLength;
    NSString *options;
    NSString *detectedName;
} MPFormatInfo;

// The first matching encoder is the default for a CLI output extension.
static const MPFormatInfo formats[] = {
    { BPSDELTA, @"Delta BPS", @"bps", "BPS1", 4, @"bps bps-delta", @"BPS" },
    { BPSPAT, @"Linear BPS", @"bps", NULL, 0, @"bps-linear", @"BPS" },
    { IPSPAT, @"IPS", @"ips", "PATCH", 5, @"ips", nil },
    { PPFPAT, @"PPF", @"ppf", "PPF", 3, @"ppf", nil },
    { XDELTAPAT, @"XDelta", @"delta xdelta dat", "\xD6\xC3\xC4\x00", 4, @"xdelta delta", nil },
    { BSDIFFPAT, @"BSDiff", @"bdf bsdiff", "BSDIFF40", 8, @"bsdiff bdf", nil },
    { UPSPAT, @"UPS", @"ups", "UPS1", 4, nil, nil },
    { RUPPAT, @"Ninja 2 (RUP)", @"rup", "NINJA2", 6, nil, nil },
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

static BOOL unchangedFile(struct stat before, struct stat after) {
    return sameFile(before, after) && before.st_size == after.st_size &&
           before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec &&
           before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec &&
           before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec &&
           before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec;
}

@implementation MPOutputSelection {
    struct stat _snapshot;
    BOOL _existed, _readable;
}

- (instancetype)initWithURL:(NSURL *)url {
    if (!(self = [super init])) return nil;
    _url = url;
    _existed = lstat(url.fileSystemRepresentation, &_snapshot) == 0;
    _readable = _existed || errno == ENOENT;
    return self;
}

- (BOOL)isCurrent {
    if (!_readable) return NO;
    struct stat current;
    if (lstat(_url.fileSystemRepresentation, &current)) return !_existed && errno == ENOENT;
    return _existed && unchangedFile(_snapshot, current);
}
@end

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
        MPPatchProgress *job = currentJob();
        if (job.cancelled) return [MPPatchResult cancelled];
        MPPatchResult *result = operation([absoluteStage stringByAppendingPathComponent:@"output"]) ?: [MPPatchResult success];
        if (job.cancelled) return [MPPatchResult cancelled];
        if (!result.published) return result;
        if (!syncStagedOutput(stageFD)) return systemError(@"Could not write the completed file to disk.");

        // Cancellation and publication have a single decision point after the disk flush.
        @synchronized (job) {
            job.cancellable = NO;
            if (job.cancelled) return [MPPatchResult cancelled];
        }
        if (replacing) {
            // Non-POSIX filesystems (ExFAT/FAT32/SMB) may reject chmod; still replace the destination.
            if (fchmodat(stageFD, "output", existing.st_mode & 0777, 0) &&
                errno != ENOTSUP && errno != EOPNOTSUPP && errno != EINVAL && errno != EPERM) {
                return systemError(@"Could not preserve destination permissions.");
            }
            struct stat current;
            if (fstatat(parentFD, name, &current, AT_SYMLINK_NOFOLLOW) || !unchangedFile(existing, current)) {
                return fileError(@"The destination changed during patching. Choose the output again.");
            }
            if (renameat(stageFD, "output", parentFD, name)) {
                return systemError(@"Could not replace the destination with the completed file.");
            }
        } else if (publishNewFile(stageFD, parentFD, name)) {
            return systemError(@"Could not publish the completed file.");
        }
        job.completedUnitCount = job.totalUnitCount;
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
        if (formats[i].options && [[formats[i].extensions componentsSeparatedByString:@" "] containsObject:ext]) {
            return formats[i].format;
        }
    }
    return UNKNOWNPAT;
}

+ (PatchFormat)creationFormatForOption:(NSString *)option {
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        if ([[formats[i].options componentsSeparatedByString:@" "] containsObject:option.lowercaseString])
            return formats[i].format;
    }
    return UNKNOWNPAT;
}

+ (NSString *)optionForFormat:(PatchFormat)format {
    const MPFormatInfo *info = infoForFormat(format);
    return info ? [info->options componentsSeparatedByString:@" "].firstObject : nil;
}

+ (NSString *)detectedNameForFormat:(PatchFormat)format {
    const MPFormatInfo *info = infoForFormat(format);
    return info && info->detectedName ? info->detectedName : [self nameForFormat:format];
}

+ (NSArray<NSNumber *> *)creationFormats {
    NSMutableArray *result = [NSMutableArray array];
    for (NSUInteger i = 0; i < MPFormatCount; i++) {
        if (formats[i].options) [result addObject:@(formats[i].format)];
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
    PatchFormat format = [self detectPatchAtPath:patch];
    MPPatchResult *result = writeOutput(patch, source, output, ^MPPatchResult *(NSString *staged) {
        switch (format) {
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
    if (result.published && !result.verification) {
        switch (format) {
            case BPSDELTA:
                result.verification = ignoreChecksum ? @"Checksum verification disabled." : @"Verified source and output CRC32 checksums.";
                break;
            case XDELTAPAT: break; // XDelta reports window coverage or the session override itself.
            case UPSPAT: result.verification = @"Verified source and output CRC32 checksums."; break;
            case RUPPAT: result.verification = @"Verified normalized source and output MD5 checksums."; break;
            case PPFPAT: result.verification = @"No output checksum. PPF checks only the source block when present."; break;
            default: result.verification = @"Unverified output. This format has no file checksum."; break;
        }
    }
    return result;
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
