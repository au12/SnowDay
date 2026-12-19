// Snow Day libretro host. Loads one libretro core at a time and speaks the libretro API to it.
// Plain C with no platform code: the same file runs the cores on tvOS, on macOS and on Linux (tests).
// SPDX-License-Identifier: GPL-3.0-or-later
#ifndef RETRO_HOST_H
#define RETRO_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "libretro.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rh_core rh_core;

// Everything the host needs from the app. All of these are called on the thread that calls rh_run().
typedef struct rh_callbacks {
    void *user;
    // A finished picture. `pixels` is NULL for a repeated frame (`dupe`) and for a frame the core drew
    // straight into the hardware framebuffer (`hardware`).
    void (*video)(void *user, const void *pixels, unsigned width, unsigned height, size_t pitch,
                  enum retro_pixel_format format, bool dupe, bool hardware);
    // Interleaved stereo, 16 bit, at the core's own sample rate.
    void (*audio)(void *user, const int16_t *frames, size_t count);
    int16_t (*input)(void *user, unsigned port, unsigned device, unsigned index, unsigned id);
    void (*log)(void *user, int level, const char *message);
    // The picture size, frame rate or sample rate changed.
    void (*av_changed)(void *user, const struct retro_system_av_info *info);
    void (*rumble)(void *user, unsigned port, bool strong, uint16_t strength);
    // Hardware rendering. `hw_prepare` is asked whether a context of this kind can be made; the app makes it
    // before the game loads. The others are the libretro hardware callbacks, passed through.
    bool (*hw_prepare)(void *user, const struct retro_hw_render_callback *request);
    uintptr_t (*hw_framebuffer)(void *user);
    retro_proc_address_t (*hw_symbol)(void *user, const char *name);
    const void *(*hw_interface)(void *user);
    void (*hw_negotiation)(void *user, const void *interface);
    unsigned preferred_hw_context;   // enum retro_hw_context_type, or RETRO_HW_CONTEXT_NONE for software only
} rh_callbacks;

typedef struct rh_option {
    const char *key;
    const char *label;
    const char *info;
    const char *value;
    const char *default_value;
    unsigned value_count;
    const char *const *values;
    const char *const *value_labels;
} rh_option;

// Loads the core library. On failure returns NULL and writes a plain reason into `error`.
rh_core *rh_open(const char *library_path, const rh_callbacks *callbacks, const char *system_dir,
                 const char *save_dir, char *error, size_t error_size);
void rh_close(rh_core *core);

const char *rh_name(const rh_core *core);
const char *rh_version(const rh_core *core);
const char *rh_extensions(const rh_core *core);
bool rh_needs_path(const rh_core *core);
// True when a game with this file extension can be handed over as bytes in memory instead of a file.
bool rh_takes_memory(const rh_core *core, const char *extension);

// Options are set before loading and may be changed while running.
void rh_set_option(rh_core *core, const char *key, const char *value);
unsigned rh_option_count(const rh_core *core);
bool rh_get_option(const rh_core *core, unsigned index, rh_option *out);

// Load a game from memory (the bytes must stay valid until rh_unload) or from a file.
bool rh_load_memory(rh_core *core, const char *name, const void *data, size_t size);
bool rh_load_file(rh_core *core, const char *path);
void rh_unload(rh_core *core);
bool rh_loaded(const rh_core *core);

void rh_av_info(const rh_core *core, struct retro_system_av_info *out);
void rh_set_controller(rh_core *core, unsigned port, unsigned device);
void rh_run(rh_core *core);
void rh_reset(rh_core *core);
/// Cheats go to the core's own cheat support (Game Genie, Action Replay, GameShark codes, whatever it reads).
void rh_cheats_clear(rh_core *core);
bool rh_cheat_set(rh_core *core, unsigned index, bool enabled, const char *code);
bool rh_supports_cheats(rh_core *core);

// Tell the core whether this frame's picture and sound will be used. Run-ahead and fast-forward turn them off.
void rh_set_output(rh_core *core, bool video, bool audio, bool fast_forward);

size_t rh_state_size(rh_core *core);
bool rh_save_state(rh_core *core, void *buffer, size_t size);
bool rh_load_state(rh_core *core, const void *buffer, size_t size);
void *rh_memory(rh_core *core, unsigned id, size_t *size);

// Hardware rendering state, valid after a successful load.
bool rh_uses_hardware(const rh_core *core);
const struct retro_hw_render_callback *rh_hw_request(const rh_core *core);
void rh_hw_context_ready(rh_core *core);
void rh_hw_context_lost(rh_core *core);

// Discs, for multi-disc games.
unsigned rh_disk_count(rh_core *core);
unsigned rh_disk_index(rh_core *core);
bool rh_disk_change(rh_core *core, unsigned index);

// Pixel conversion to BGRA8888 (alpha set), for the software path.
void rh_to_bgra(const void *src, unsigned width, unsigned height, size_t pitch, enum retro_pixel_format format,
                uint32_t *dst, size_t dst_pitch);

// ---- Audio: resampler into a ring buffer the output device drains --------------------------------------------

typedef struct rh_audio rh_audio;
rh_audio *rh_audio_create(double output_rate, unsigned capacity_frames);
void rh_audio_destroy(rh_audio *a);
void rh_audio_set_input_rate(rh_audio *a, double input_rate);
// Emulation thread. Resamples and queues; nudges the rate a little to keep the queue near half full.
void rh_audio_push(rh_audio *a, const int16_t *frames, size_t count);
// Audio thread. Fills `out` with `count` stereo float frames, silence when the queue runs dry.
unsigned rh_audio_pull(rh_audio *a, float *out, unsigned count);
unsigned rh_audio_queued(const rh_audio *a);
void rh_audio_clear(rh_audio *a);
unsigned rh_audio_underruns(const rh_audio *a);

// ---- Rewind: a ring of save states stored as differences ------------------------------------------------------

typedef struct rh_rewind rh_rewind;
rh_rewind *rh_rewind_create(size_t state_size, size_t budget_bytes);
void rh_rewind_destroy(rh_rewind *r);
// Store the current state (a full copy is kept; older ones are held as compressed differences).
void rh_rewind_push(rh_rewind *r, const void *state);
// Step back one stored state. Returns false when there is nothing older.
bool rh_rewind_pop(rh_rewind *r, void *state_out);
unsigned rh_rewind_count(const rh_rewind *r);
void rh_rewind_clear(rh_rewind *r);

#ifdef __cplusplus
}
#endif
#endif
