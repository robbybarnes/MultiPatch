//
//  flips-support.cpp
//  MultiPatcher
//

#include "flips.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <unistd.h>

// Flips' libc writer buffers through stdio and ignores fclose, so a write that fails when the buffer
// is flushed still reports success. This writer issues each write directly and reports every failure
// from append, where Flips checks it. Flips writes whole buffers, so there is no per-byte syscall cost.
class filewrite_checked : public filewrite {
    int fd;

    filewrite_checked(int fd) : fd(fd) {}

public:
    static filewrite* create(const char * filename)
    {
        int fd = open(filename, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0666);
        return fd < 0 ? NULL : new filewrite_checked(fd);
    }

    bool append(const uint8_t* data, size_t len)
    {
        while (len > 0) {
            ssize_t written = ::write(fd, data, len > INT_MAX ? INT_MAX : len);
            if (written < 0 && errno == EINTR) continue;
            if (written <= 0) return false;
            data += written;
            len -= (size_t)written;
        }
        return true;
    }

    // The engine syncs the completed file before publishing it, which reports any deferred error.
    ~filewrite_checked() { close(fd); }
};

file* file::create(const char * filename) { return file::create_libc(filename); }
filewrite* filewrite::create(const char * filename) { return filewrite_checked::create(filename); }
filemap* filemap::create(const char * filename) { return filemap::create_fallback(filename); }
