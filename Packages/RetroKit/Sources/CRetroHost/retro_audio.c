// Snow Day libretro host: audio queue with rate control, and the rewind buffer.
// SPDX-License-Identifier: GPL-3.0-or-later
#include "retro_host.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// ---- Audio -----------------------------------------------------------------------------------------------------
// One writer (the emulation thread) and one reader (the audio device) share a ring of stereo float frames.
// The writer resamples from the core's rate to the device's, and bends the rate by up to half a percent to
// keep the ring near half full. That is what lets the picture follow the display's refresh exactly while the
// sound neither runs dry nor piles up.

struct rh_audio {
    float *ring;              // capacity * 2 floats
    unsigned capacity;        // frames, a power of two
    atomic_uint read_pos;
    atomic_uint write_pos;
    atomic_uint underruns;
    double output_rate;
    double input_rate;
    double position;          // fractional read position into the incoming block
    float last_left, last_right;
};

rh_audio *rh_audio_create(double output_rate, unsigned capacity_frames) {
    rh_audio *a = (rh_audio *)calloc(1, sizeof *a);
    if (!a) return NULL;
    unsigned cap = 1024;
    while (cap < capacity_frames) cap <<= 1;
    a->capacity = cap;
    a->ring = (float *)calloc((size_t)cap * 2, sizeof(float));
    a->output_rate = output_rate > 1000 ? output_rate : 48000;
    a->input_rate = a->output_rate;
    if (!a->ring) { free(a); return NULL; }
    return a;
}

void rh_audio_destroy(rh_audio *a) {
    if (!a) return;
    free(a->ring);
    free(a);
}

void rh_audio_set_input_rate(rh_audio *a, double input_rate) {
    if (a && input_rate > 1000) a->input_rate = input_rate;
}

unsigned rh_audio_queued(const rh_audio *a) {
    if (!a) return 0;
    return atomic_load(&a->write_pos) - atomic_load(&a->read_pos);
}

unsigned rh_audio_underruns(const rh_audio *a) { return a ? atomic_load(&a->underruns) : 0; }

void rh_audio_clear(rh_audio *a) {
    if (!a) return;
    atomic_store(&a->read_pos, atomic_load(&a->write_pos));
    a->position = 0;
}

void rh_audio_push(rh_audio *a, const int16_t *frames, size_t count) {
    if (!a || !frames || !count) return;
    unsigned write = atomic_load(&a->write_pos);
    unsigned read = atomic_load(&a->read_pos);
    unsigned queued = write - read;
    double fill = (double)queued / (double)a->capacity;
    // Fuller than half: consume the input a touch faster (fewer output frames). Emptier: a touch slower.
    double bend = 1.0 + 0.005 * (fill - 0.5) * 2.0;
    double step = (a->input_rate / a->output_rate) * bend;
    const float scale = 1.0f / 32768.0f;
    double pos = a->position;
    unsigned mask = a->capacity - 1;
    while (pos < (double)count) {
        if (write - read >= a->capacity - 1) {            // full: drop the rest of this block
            read = atomic_load(&a->read_pos);
            if (write - read >= a->capacity - 1) break;
        }
        size_t i = (size_t)pos;
        double frac = pos - (double)i;
        float l0, r0, l1, r1;
        if (i == 0 && pos < 0) { l0 = a->last_left; r0 = a->last_right; } else { l0 = frames[i * 2] * scale; r0 = frames[i * 2 + 1] * scale; }
        if (i + 1 < count) { l1 = frames[(i + 1) * 2] * scale; r1 = frames[(i + 1) * 2 + 1] * scale; } else { l1 = l0; r1 = r0; }
        unsigned slot = (write & mask) * 2;
        a->ring[slot] = l0 + (float)frac * (l1 - l0);
        a->ring[slot + 1] = r0 + (float)frac * (r1 - r0);
        write++;
        pos += step;
    }
    a->position = pos - (double)count;
    if (a->position < 0) a->position = 0;
    a->last_left = frames[(count - 1) * 2] * scale;
    a->last_right = frames[(count - 1) * 2 + 1] * scale;
    atomic_store(&a->write_pos, write);
}

unsigned rh_audio_pull(rh_audio *a, float *out, unsigned count) {
    if (!out) return 0;
    if (!a) { memset(out, 0, (size_t)count * 2 * sizeof(float)); return 0; }
    unsigned read = atomic_load(&a->read_pos);
    unsigned write = atomic_load(&a->write_pos);
    unsigned available = write - read;
    unsigned take = available < count ? available : count;
    unsigned mask = a->capacity - 1;
    for (unsigned i = 0; i < take; i++) {
        unsigned slot = ((read + i) & mask) * 2;
        out[i * 2] = a->ring[slot];
        out[i * 2 + 1] = a->ring[slot + 1];
    }
    if (take < count) {
        memset(out + (size_t)take * 2, 0, (size_t)(count - take) * 2 * sizeof(float));
        atomic_fetch_add(&a->underruns, 1);
    }
    atomic_store(&a->read_pos, read + take);
    return take;
}

// ---- Rewind ----------------------------------------------------------------------------------------------------
// The newest state is kept whole. Each older one is kept as the difference to the state after it, with the
// runs of unchanged bytes squeezed out; consecutive states of an 8-bit or 16-bit console differ very little.

typedef struct {
    uint8_t *data;
    size_t size;
} blob_t;

struct rh_rewind {
    size_t state_size;
    size_t budget;
    size_t used;
    uint8_t *last;
    bool has_last;
    blob_t *blobs;            // circular
    unsigned capacity, head, count;
    uint8_t *scratch;
};

rh_rewind *rh_rewind_create(size_t state_size, size_t budget_bytes) {
    if (!state_size) return NULL;
    rh_rewind *r = (rh_rewind *)calloc(1, sizeof *r);
    if (!r) return NULL;
    r->state_size = state_size;
    r->budget = budget_bytes;
    r->capacity = 4096;
    r->last = (uint8_t *)malloc(state_size);
    r->scratch = (uint8_t *)malloc(state_size + state_size / 2 + 64);
    r->blobs = (blob_t *)calloc(r->capacity, sizeof(blob_t));
    if (!r->last || !r->scratch || !r->blobs) { rh_rewind_destroy(r); return NULL; }
    return r;
}

void rh_rewind_clear(rh_rewind *r) {
    if (!r) return;
    for (unsigned i = 0; i < r->count; i++) free(r->blobs[(r->head + i) % r->capacity].data);
    r->count = 0;
    r->head = 0;
    r->used = 0;
    r->has_last = false;
}

void rh_rewind_destroy(rh_rewind *r) {
    if (!r) return;
    rh_rewind_clear(r);
    free(r->blobs);
    free(r->last);
    free(r->scratch);
    free(r);
}

unsigned rh_rewind_count(const rh_rewind *r) { return r ? r->count : 0; }

static void drop_oldest(rh_rewind *r) {
    if (!r->count) return;
    blob_t *b = &r->blobs[r->head];
    r->used -= b->size;
    free(b->data);
    b->data = NULL;
    r->head = (r->head + 1) % r->capacity;
    r->count--;
}

// Encodes a XOR b as [u32 same][u32 different][different bytes]... Returns the encoded size.
static size_t encode_diff(const uint8_t *a, const uint8_t *b, size_t n, uint8_t *out) {
    size_t o = 0, i = 0;
    while (i < n) {
        size_t same = 0;
        while (i + same < n && a[i + same] == b[i + same]) same++;
        i += same;
        // The changed run ends where 16 unchanged bytes follow (a shorter gap isn't worth a header) or at the end.
        size_t diff = 0, run = 0;
        while (i + diff < n) {
            if (a[i + diff] == b[i + diff]) {
                if (++run >= 16) { diff -= 15; run = 0; break; }
            } else {
                run = 0;
            }
            diff++;
        }
        if (run > 0) diff -= run;                 // unchanged bytes at the very end
        uint32_t s = (uint32_t)same, d = (uint32_t)diff;
        memcpy(out + o, &s, 4);
        memcpy(out + o + 4, &d, 4);
        o += 8;
        for (size_t k = 0; k < diff; k++) out[o + k] = a[i + k] ^ b[i + k];
        o += diff;
        i += diff;
    }
    return o;
}

static void apply_diff(uint8_t *state, const uint8_t *diff, size_t diff_size, size_t n) {
    size_t o = 0, i = 0;
    while (o + 8 <= diff_size && i <= n) {
        uint32_t same, d;
        memcpy(&same, diff + o, 4); memcpy(&d, diff + o + 4, 4);
        o += 8;
        i += same;
        if (i + d > n || o + d > diff_size) break;
        for (uint32_t k = 0; k < d; k++) state[i + k] ^= diff[o + k];
        o += d;
        i += d;
    }
}

void rh_rewind_push(rh_rewind *r, const void *state) {
    if (!r || !state) return;
    if (!r->has_last) {
        memcpy(r->last, state, r->state_size);
        r->has_last = true;
        return;
    }
    size_t size = encode_diff(r->last, (const uint8_t *)state, r->state_size, r->scratch);
    while (r->count && (r->used + size > r->budget || r->count >= r->capacity)) drop_oldest(r);
    if (size > r->budget) { memcpy(r->last, state, r->state_size); return; }
    uint8_t *copy = (uint8_t *)malloc(size ? size : 1);
    if (!copy) return;
    memcpy(copy, r->scratch, size);
    blob_t *b = &r->blobs[(r->head + r->count) % r->capacity];
    b->data = copy;
    b->size = size;
    r->count++;
    r->used += size;
    memcpy(r->last, state, r->state_size);
}

bool rh_rewind_pop(rh_rewind *r, void *state_out) {
    if (!r || !state_out || !r->has_last || !r->count) return false;
    blob_t *b = &r->blobs[(r->head + r->count - 1) % r->capacity];
    apply_diff(r->last, b->data, b->size, r->state_size);
    r->used -= b->size;
    free(b->data);
    b->data = NULL;
    r->count--;
    memcpy(state_out, r->last, r->state_size);
    return true;
}
