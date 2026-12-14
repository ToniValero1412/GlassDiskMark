// Funciones de sistema que Swift no importa directamente (macros o símbolos tras _GNU_SOURCE).
#define _GNU_SOURCE
#include "CSystem.h"

#if defined(__linux__)

#include <errno.h>
#include <fcntl.h>
#include <sys/random.h>
#include <sys/vfs.h>

int gdm_o_direct(void) { return O_DIRECT; }

int gdm_fill_random(void *buffer, size_t count) {
    unsigned char *p = buffer;
    while (count > 0) {
        ssize_t n = getrandom(p, count, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        p += n;
        count -= (size_t)n;
    }
    return 0;
}

long gdm_fs_magic(const char *path) {
    struct statfs fs;
    return statfs(path, &fs) == 0 ? (long)fs.f_type : 0;
}

#elif defined(__APPLE__)

#include <stdlib.h>

int gdm_o_direct(void) { return 0; }
int gdm_fill_random(void *buffer, size_t count) { arc4random_buf(buffer, count); return 0; }
long gdm_fs_magic(const char *path) { (void)path; return 0; }

#elif defined(_WIN32)

#include <windows.h>
#include <bcrypt.h>
#pragma comment(lib, "bcrypt")

int gdm_o_direct(void) { return 0; }

int gdm_fill_random(void *buffer, size_t count) {
    unsigned char *p = buffer;
    while (count > 0) {
        ULONG chunk = count > 0x40000000 ? 0x40000000 : (ULONG)count;
        if (BCryptGenRandom(NULL, p, chunk, BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) return -1;
        p += chunk;
        count -= chunk;
    }
    return 0;
}

long gdm_fs_magic(const char *path) { (void)path; return 0; }

#else

int gdm_o_direct(void) { return 0; }
int gdm_fill_random(void *buffer, size_t count) { (void)buffer; (void)count; return -1; }
long gdm_fs_magic(const char *path) { (void)path; return 0; }

#endif
