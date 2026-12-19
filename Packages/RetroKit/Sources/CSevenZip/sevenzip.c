// Snow Day: a small wrapper over the LZMA SDK's 7z decoder (public domain) for archives held in memory.
// SPDX-License-Identifier: GPL-3.0-or-later
#include "sevenzip.h"
#include <stdlib.h>
#include <string.h>
#include "lzma/7z.h"
#include "lzma/7zAlloc.h"
#include "lzma/7zCrc.h"

// A look-in stream over a buffer in memory, so nothing touches the disk.
typedef struct {
  ILookInStream vt;
  const uint8_t *data;
  size_t size;
  size_t pos;
} MemLookStream;

static SRes mem_look(ILookInStreamPtr pp, const void **buf, size_t *size) {
  MemLookStream *p = Z7_CONTAINER_FROM_VTBL(pp, MemLookStream, vt);
  size_t left = p->size - p->pos;
  if (*size > left) *size = left;
  *buf = p->data + p->pos;
  return SZ_OK;
}

static SRes mem_skip(ILookInStreamPtr pp, size_t offset) {
  MemLookStream *p = Z7_CONTAINER_FROM_VTBL(pp, MemLookStream, vt);
  size_t left = p->size - p->pos;
  p->pos += offset > left ? left : offset;
  return SZ_OK;
}

static SRes mem_read(ILookInStreamPtr pp, void *buf, size_t *size) {
  MemLookStream *p = Z7_CONTAINER_FROM_VTBL(pp, MemLookStream, vt);
  size_t left = p->size - p->pos;
  if (*size > left) *size = left;
  memcpy(buf, p->data + p->pos, *size);
  p->pos += *size;
  return SZ_OK;
}

static SRes mem_seek(ILookInStreamPtr pp, Int64 *pos, ESzSeek origin) {
  MemLookStream *p = Z7_CONTAINER_FROM_VTBL(pp, MemLookStream, vt);
  Int64 base = origin == SZ_SEEK_SET ? 0 : origin == SZ_SEEK_CUR ? (Int64)p->pos : (Int64)p->size;
  Int64 target = base + *pos;
  if (target < 0 || (UInt64)target > p->size) return SZ_ERROR_PARAM;
  p->pos = (size_t)target;
  *pos = target;
  return SZ_OK;
}

struct sz_archive {
  MemLookStream stream;
  CSzArEx db;
  ISzAlloc alloc;
  ISzAlloc allocTemp;
  UInt32 blockIndex;
  Byte *outBuffer;
  size_t outBufferSize;
};

static int crc_ready = 0;

sz_archive *sz_open(const uint8_t *data, size_t size, int *error) {
  if (!crc_ready) { CrcGenerateTable(); crc_ready = 1; }
  sz_archive *a = (sz_archive *)calloc(1, sizeof(sz_archive));
  if (!a) { if (error) *error = SZ_ERROR_MEM; return NULL; }
  a->stream.vt.Look = mem_look;
  a->stream.vt.Skip = mem_skip;
  a->stream.vt.Read = mem_read;
  a->stream.vt.Seek = mem_seek;
  a->stream.data = data;
  a->stream.size = size;
  a->alloc.Alloc = SzAlloc;
  a->alloc.Free = SzFree;
  a->allocTemp.Alloc = SzAllocTemp;
  a->allocTemp.Free = SzFreeTemp;
  a->blockIndex = 0xFFFFFFFF;
  SzArEx_Init(&a->db);
  SRes res = SzArEx_Open(&a->db, &a->stream.vt, &a->alloc, &a->allocTemp);
  if (res != SZ_OK) {
    SzArEx_Free(&a->db, &a->alloc);
    free(a);
    if (error) *error = res;
    return NULL;
  }
  if (error) *error = 0;
  return a;
}

uint32_t sz_count(const sz_archive *a) { return a->db.NumFiles; }
int sz_is_dir(const sz_archive *a, uint32_t index) { return SzArEx_IsDir(&a->db, index); }
uint64_t sz_size(const sz_archive *a, uint32_t index) { return SzArEx_GetFileSize(&a->db, index); }

size_t sz_name(const sz_archive *a, uint32_t index, char *out, size_t cap) {
  size_t len16 = SzArEx_GetFileNameUtf16(&a->db, index, NULL);
  UInt16 *name16 = (UInt16 *)malloc(len16 * sizeof(UInt16));
  if (!name16) { if (cap) out[0] = 0; return 0; }
  SzArEx_GetFileNameUtf16(&a->db, index, name16);
  size_t n = 0;
  #define PUT(b) do { if (n + 1 < cap) out[n] = (char)(b); n++; } while (0)
  for (size_t i = 0; i < len16 && name16[i]; i++) {
    uint32_t c = name16[i];
    if (c >= 0xD800 && c < 0xDC00 && i + 1 < len16 && name16[i + 1] >= 0xDC00 && name16[i + 1] < 0xE000) {
      c = 0x10000 + ((c - 0xD800) << 10) + (name16[i + 1] - 0xDC00);
      i++;
    }
    if (c < 0x80) { PUT(c); }
    else if (c < 0x800) { PUT(0xC0 | (c >> 6)); PUT(0x80 | (c & 0x3F)); }
    else if (c < 0x10000) { PUT(0xE0 | (c >> 12)); PUT(0x80 | ((c >> 6) & 0x3F)); PUT(0x80 | (c & 0x3F)); }
    else { PUT(0xF0 | (c >> 18)); PUT(0x80 | ((c >> 12) & 0x3F)); PUT(0x80 | ((c >> 6) & 0x3F)); PUT(0x80 | (c & 0x3F)); }
  }
  #undef PUT
  if (cap) out[n < cap ? n : cap - 1] = 0;
  free(name16);
  return n;
}

int sz_extract(sz_archive *a, uint32_t index, uint8_t **out, size_t *out_size) {
  size_t offset = 0, processed = 0;
  SRes res = SzArEx_Extract(&a->db, &a->stream.vt, index, &a->blockIndex, &a->outBuffer, &a->outBufferSize,
                            &offset, &processed, &a->alloc, &a->allocTemp);
  if (res != SZ_OK) return res;
  uint8_t *copy = (uint8_t *)malloc(processed ? processed : 1);
  if (!copy) return SZ_ERROR_MEM;
  memcpy(copy, a->outBuffer + offset, processed);
  *out = copy;
  *out_size = processed;
  return 0;
}

void sz_free(void *buffer) { free(buffer); }

void sz_close(sz_archive *a) {
  if (!a) return;
  ISzAlloc_Free(&a->alloc, a->outBuffer);
  SzArEx_Free(&a->db, &a->alloc);
  free(a);
}
