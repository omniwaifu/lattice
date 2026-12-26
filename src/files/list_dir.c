#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <string.h>

#include "moonbit.h"

/* Copy each entry name and its NUL into buffer while it fits. Returns the bytes
 * the full listing needs, which exceeds capacity when names were left out, or a
 * negated errno. The size limit lets the caller double it without overflow. */
MOONBIT_FFI_EXPORT int32_t lattice_list_dir(const char *path, uint8_t *buffer,
                                            int32_t capacity) {
    DIR *dir = opendir(path);
    if (!dir) return -errno;
    size_t needed = 0;
    int error = 0;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (!entry) {
            error = errno;
            break;
        }
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        size_t length = strlen(entry->d_name) + 1;
        if (needed + length > INT32_MAX / 2) {
            error = EOVERFLOW;
            break;
        }
        if (needed + length <= (size_t)capacity)
            memcpy(buffer + needed, entry->d_name, length);
        needed += length;
    }
    closedir(dir);
    return error ? -error : (int32_t)needed;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t lattice_error_message(int32_t error) {
    const char *message = strerror(error);
    size_t length = strlen(message);
    moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)length, 0);
    memcpy(bytes, message, length);
    return bytes;
}
#endif
