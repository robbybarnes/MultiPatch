#import <Foundation/Foundation.h>
#include <copyfile.h>
#include <fcntl.h>
#include <unistd.h>

// In-place codecs receive a writable private copy. Creation honors the caller's umask.
static inline BOOL MPCopyInput(NSString *input, NSString *output) {
    int source = open(input.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (source < 0) return NO;
    int dest = open(output.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
    BOOL copied = dest >= 0 && fcopyfile(source, dest, NULL, COPYFILE_DATA) == 0;
    if (dest >= 0 && close(dest)) copied = NO;
    close(source);
    return copied;
}
