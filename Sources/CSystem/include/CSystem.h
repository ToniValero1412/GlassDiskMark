#ifndef GLASSDISKMARK_CSYSTEM_H
#define GLASSDISKMARK_CSYSTEM_H

#include <stddef.h>

/// O_DIRECT en Linux, que Swift no ve sin _GNU_SOURCE. 0 en el resto de sistemas.
int gdm_o_direct(void);

/// Rellena `buffer` con bytes aleatorios del sistema (no comprimibles). Devuelve 0 si va bien.
int gdm_fill_random(void *buffer, size_t count);

/// Número mágico del sistema de archivos de `path` (statfs.f_type) en Linux; 0 si no se sabe.
long gdm_fs_magic(const char *path);

#endif
