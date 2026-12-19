// Snow Day: a small wrapper over the LZMA SDK's 7z decoder (public domain) for archives held in memory.
// SPDX-License-Identifier: GPL-3.0-or-later
#ifndef SNOWDAY_SEVENZIP_H
#define SNOWDAY_SEVENZIP_H
#include <stddef.h>
#include <stdint.h>

typedef struct sz_archive sz_archive;

/// Opens an archive whose bytes stay owned by the caller and must outlive the handle. NULL if it isn't a 7z
/// archive this decoder can read; *error then holds the LZMA SDK's code.
sz_archive *sz_open(const uint8_t *data, size_t size, int *error);
uint32_t sz_count(const sz_archive *a);
int sz_is_dir(const sz_archive *a, uint32_t index);
uint64_t sz_size(const sz_archive *a, uint32_t index);
/// The entry's name in UTF-8, written into out (always terminated). Returns the full length needed.
size_t sz_name(const sz_archive *a, uint32_t index, char *out, size_t cap);
/// Unpacks one entry into a new buffer, freed with sz_free. Returns 0 on success, an LZMA SDK code otherwise.
int sz_extract(sz_archive *a, uint32_t index, uint8_t **out, size_t *out_size);
void sz_free(void *buffer);
void sz_close(sz_archive *a);

#endif
