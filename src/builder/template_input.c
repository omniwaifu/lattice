#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <sys/stat.h>

int lattice_template_component_allowed(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) return errno == ENOENT;
    return S_ISREG(st.st_mode) || S_ISDIR(st.st_mode);
}
#else
#include <stdlib.h>
#include <windows.h>

int lattice_template_component_allowed(const char *path) {
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    if (!length) return 0;
    wchar_t *wide = malloc(sizeof(*wide) * length);
    if (!wide) return 0;
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, length)) {
        free(wide);
        return 0;
    }
    DWORD attributes = GetFileAttributesW(wide);
    DWORD error = GetLastError();
    free(wide);
    if (attributes == INVALID_FILE_ATTRIBUTES)
        return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND;
    return !(attributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DEVICE));
}
#endif
