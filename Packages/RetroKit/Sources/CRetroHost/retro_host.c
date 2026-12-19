// Snow Day libretro host: core loading, the environment callback, options, states and discs.
// SPDX-License-Identifier: GPL-3.0-or-later
#include "retro_host.h"

#include <dlfcn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#define RH_MAX_OPTIONS 512
#define RH_MAX_VALUES RETRO_NUM_CORE_OPTION_VALUES_MAX

typedef struct {
    char *key, *label, *info, *value, *default_value;
    char *values[RH_MAX_VALUES];
    char *labels[RH_MAX_VALUES];
    unsigned value_count;
} option_t;

struct rh_core {
    void *handle;
    rh_callbacks cb;
    char *system_dir, *save_dir;

    void (*retro_init)(void);
    void (*retro_deinit)(void);
    unsigned (*retro_api_version)(void);
    void (*retro_get_system_info)(struct retro_system_info *);
    void (*retro_get_system_av_info)(struct retro_system_av_info *);
    void (*retro_set_environment)(retro_environment_t);
    void (*retro_set_video_refresh)(retro_video_refresh_t);
    void (*retro_set_audio_sample)(retro_audio_sample_t);
    void (*retro_set_audio_sample_batch)(retro_audio_sample_batch_t);
    void (*retro_set_input_poll)(retro_input_poll_t);
    void (*retro_set_input_state)(retro_input_state_t);
    void (*retro_set_controller_port_device)(unsigned, unsigned);
    void (*retro_reset)(void);
    void (*retro_run)(void);
    size_t (*retro_serialize_size)(void);
    bool (*retro_serialize)(void *, size_t);
    bool (*retro_unserialize)(const void *, size_t);
    bool (*retro_load_game)(const struct retro_game_info *);
    void (*retro_unload_game)(void);
    void *(*retro_get_memory_data)(unsigned);
    size_t (*retro_get_memory_size)(unsigned);
    void (*retro_cheat_reset)(void);
    void (*retro_cheat_set)(unsigned, bool, const char *);

    struct retro_system_info info;
    struct retro_system_av_info av;
    enum retro_pixel_format format;
    bool initialized, loaded;

    option_t options[RH_MAX_OPTIONS];
    unsigned option_count;
    bool options_dirty;
    // Options set before the core has declared them.
    char *pending_keys[RH_MAX_OPTIONS];
    char *pending_values[RH_MAX_OPTIONS];
    unsigned pending_count;

    bool hw_active;
    struct retro_hw_render_callback hw;

    bool disk_ext;
    struct retro_disk_control_ext_callback disk;

    bool want_video, want_audio, fast_forward;
    char *content_path;
    // Extensions the core will take from memory even though it asks for a path by default ("nes|fds").
    char *memory_extensions;
    struct retro_game_info_ext ext;
    bool has_ext;
    char *ext_dir, *ext_name, *ext_ext;
};

// libretro callbacks carry no context pointer and only one core is ever loaded, so one global is the design.
static rh_core *g_core = NULL;

static char *dup_string(const char *s) {
    if (!s) return NULL;
    size_t n = strlen(s) + 1;
    char *copy = (char *)malloc(n);
    if (copy) memcpy(copy, s, n);
    return copy;
}

static void host_log(rh_core *c, int level, const char *fmt, ...) {
    if (!c || !c->cb.log) return;
    char line[2048];
    va_list args;
    va_start(args, fmt);
    vsnprintf(line, sizeof line, fmt, args);
    va_end(args);
    size_t n = strlen(line);
    while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
    c->cb.log(c->cb.user, level, line);
}

static void core_log(enum retro_log_level level, const char *fmt, ...) {
    rh_core *c = g_core;
    if (!c || !c->cb.log) return;
    char line[2048];
    va_list args;
    va_start(args, fmt);
    vsnprintf(line, sizeof line, fmt, args);
    va_end(args);
    size_t n = strlen(line);
    while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
    c->cb.log(c->cb.user, (int)level, line);
}

// ---- Options ---------------------------------------------------------------------------------------------------

static option_t *find_option(rh_core *c, const char *key) {
    for (unsigned i = 0; i < c->option_count; i++)
        if (strcmp(c->options[i].key, key) == 0) return &c->options[i];
    return NULL;
}

static void free_option(option_t *o) {
    free(o->key); free(o->label); free(o->info); free(o->value); free(o->default_value);
    for (unsigned i = 0; i < o->value_count; i++) { free(o->values[i]); free(o->labels[i]); }
    memset(o, 0, sizeof *o);
}

static void clear_options(rh_core *c) {
    for (unsigned i = 0; i < c->option_count; i++) free_option(&c->options[i]);
    c->option_count = 0;
}

static bool option_allows(const option_t *o, const char *value) {
    for (unsigned i = 0; i < o->value_count; i++)
        if (strcmp(o->values[i], value) == 0) return true;
    return false;
}

static void apply_pending(rh_core *c, option_t *o) {
    for (unsigned i = 0; i < c->pending_count; i++) {
        if (strcmp(c->pending_keys[i], o->key) != 0) continue;
        if (option_allows(o, c->pending_values[i])) {
            free(o->value);
            o->value = dup_string(c->pending_values[i]);
        } else {
            host_log(c, RETRO_LOG_WARN, "Option %s has no value \"%s\"; keeping \"%s\".", o->key, c->pending_values[i], o->value);
        }
    }
}

static option_t *add_option(rh_core *c, const char *key, const char *label, const char *info, const char *def) {
    if (!key || c->option_count >= RH_MAX_OPTIONS) return NULL;
    option_t *o = find_option(c, key);
    char *kept = NULL;
    if (o) { kept = dup_string(o->value); free_option(o); } else { o = &c->options[c->option_count++]; }
    o->key = dup_string(key);
    o->label = dup_string(label ? label : key);
    o->info = dup_string(info ? info : "");
    o->default_value = dup_string(def);
    o->value = kept;
    return o;
}

static void finish_option(rh_core *c, option_t *o) {
    if (o->value_count == 0) return;
    if (!o->default_value || !option_allows(o, o->default_value)) {
        free(o->default_value);
        o->default_value = dup_string(o->values[0]);
    }
    if (!o->value || !option_allows(o, o->value)) {
        free(o->value);
        o->value = dup_string(o->default_value);
    }
    apply_pending(c, o);
}

static void add_value(option_t *o, const char *value, const char *label) {
    if (!value || o->value_count >= RH_MAX_VALUES) return;
    o->values[o->value_count] = dup_string(value);
    o->labels[o->value_count] = dup_string(label ? label : value);
    o->value_count++;
}

static void set_variables_v0(rh_core *c, const struct retro_variable *vars) {
    for (; vars && vars->key; vars++) {
        if (!vars->value) continue;
        // "Description; first|second|third" with the first value as the default.
        const char *semi = strchr(vars->value, ';');
        if (!semi) continue;
        char *label = (char *)malloc((size_t)(semi - vars->value) + 1);
        memcpy(label, vars->value, (size_t)(semi - vars->value));
        label[semi - vars->value] = 0;
        const char *list = semi + 1;
        while (*list == ' ') list++;
        option_t *o = add_option(c, vars->key, label, "", NULL);
        free(label);
        if (!o) continue;
        char *copy = dup_string(list);
        char *save = NULL;
        for (char *tok = strtok_r(copy, "|", &save); tok; tok = strtok_r(NULL, "|", &save)) add_value(o, tok, tok);
        free(copy);
        finish_option(c, o);
    }
}

static void set_options_v1(rh_core *c, const struct retro_core_option_definition *defs) {
    for (; defs && defs->key; defs++) {
        option_t *o = add_option(c, defs->key, defs->desc, defs->info, defs->default_value);
        if (!o) continue;
        for (unsigned i = 0; i < RETRO_NUM_CORE_OPTION_VALUES_MAX && defs->values[i].value; i++)
            add_value(o, defs->values[i].value, defs->values[i].label);
        finish_option(c, o);
    }
}

static void set_options_v2(rh_core *c, const struct retro_core_options_v2 *opts) {
    if (!opts) return;
    for (const struct retro_core_option_v2_definition *d = opts->definitions; d && d->key; d++) {
        option_t *o = add_option(c, d->key, d->desc, d->info, d->default_value);
        if (!o) continue;
        for (unsigned i = 0; i < RETRO_NUM_CORE_OPTION_VALUES_MAX && d->values[i].value; i++)
            add_value(o, d->values[i].value, d->values[i].label);
        finish_option(c, o);
    }
}

void rh_set_option(rh_core *c, const char *key, const char *value) {
    if (!c || !key || !value) return;
    option_t *o = find_option(c, key);
    if (o) {
        if (!option_allows(o, value)) {
            host_log(c, RETRO_LOG_WARN, "Option %s has no value \"%s\".", key, value);
            return;
        }
        if (o->value && strcmp(o->value, value) == 0) return;
        free(o->value);
        o->value = dup_string(value);
        c->options_dirty = true;
        return;
    }
    for (unsigned i = 0; i < c->pending_count; i++) {
        if (strcmp(c->pending_keys[i], key) == 0) {
            free(c->pending_values[i]);
            c->pending_values[i] = dup_string(value);
            return;
        }
    }
    if (c->pending_count < RH_MAX_OPTIONS) {
        c->pending_keys[c->pending_count] = dup_string(key);
        c->pending_values[c->pending_count] = dup_string(value);
        c->pending_count++;
    }
}

unsigned rh_option_count(const rh_core *c) { return c ? c->option_count : 0; }

bool rh_get_option(const rh_core *c, unsigned index, rh_option *out) {
    if (!c || !out || index >= c->option_count) return false;
    const option_t *o = &c->options[index];
    out->key = o->key;
    out->label = o->label;
    out->info = o->info;
    out->value = o->value;
    out->default_value = o->default_value;
    out->value_count = o->value_count;
    out->values = (const char *const *)o->values;
    out->value_labels = (const char *const *)o->labels;
    return true;
}

// ---- Environment -----------------------------------------------------------------------------------------------

static bool rumble_set(unsigned port, enum retro_rumble_effect effect, uint16_t strength) {
    rh_core *c = g_core;
    if (!c || !c->cb.rumble) return false;
    c->cb.rumble(c->cb.user, port, effect == RETRO_RUMBLE_STRONG, strength);
    return true;
}

static retro_time_t perf_time_usec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (retro_time_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}
static retro_perf_tick_t perf_counter(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (retro_perf_tick_t)ts.tv_sec * 1000000000ull + (retro_perf_tick_t)ts.tv_nsec;
}
static uint64_t perf_cpu_features(void) { return 0; }
static void perf_log(void) {}
static void perf_register(struct retro_perf_counter *counter) { if (counter) counter->registered = true; }
static void perf_start(struct retro_perf_counter *counter) { (void)counter; }
static void perf_stop(struct retro_perf_counter *counter) { (void)counter; }

static uintptr_t hw_get_framebuffer(void) {
    rh_core *c = g_core;
    return (c && c->cb.hw_framebuffer) ? c->cb.hw_framebuffer(c->cb.user) : 0;
}
static retro_proc_address_t hw_get_proc(const char *name) {
    rh_core *c = g_core;
    return (c && c->cb.hw_symbol) ? c->cb.hw_symbol(c->cb.user, name) : NULL;
}

static bool environment(unsigned cmd, void *data) {
    rh_core *c = g_core;
    if (!c) return false;
    switch (cmd) {
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
        enum retro_pixel_format f = *(const enum retro_pixel_format *)data;
        if (f != RETRO_PIXEL_FORMAT_0RGB1555 && f != RETRO_PIXEL_FORMAT_XRGB8888 && f != RETRO_PIXEL_FORMAT_RGB565) return false;
        c->format = f;
        return true;
    }
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_CORE_ASSETS_DIRECTORY:
        *(const char **)data = c->system_dir;
        return c->system_dir != NULL;
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
        *(const char **)data = c->save_dir;
        return c->save_dir != NULL;
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
        ((struct retro_log_callback *)data)->log = core_log;
        return true;
    case RETRO_ENVIRONMENT_GET_CAN_DUPE:
        *(bool *)data = true;
        return true;
    case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
        *(unsigned *)data = 2;
        return true;
    case RETRO_ENVIRONMENT_SET_VARIABLES:
        set_variables_v0(c, (const struct retro_variable *)data);
        return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS:
        set_options_v1(c, (const struct retro_core_option_definition *)data);
        return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL:
        set_options_v1(c, ((const struct retro_core_options_intl *)data)->us);
        return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2:
        set_options_v2(c, (const struct retro_core_options_v2 *)data);
        return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL:
        set_options_v2(c, ((const struct retro_core_options_v2_intl *)data)->us);
        return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_DISPLAY:
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK:
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        struct retro_variable *v = (struct retro_variable *)data;
        if (!v || !v->key) return false;
        option_t *o = find_option(c, v->key);
        if (o && o->value) { v->value = o->value; return true; }
        for (unsigned i = 0; i < c->pending_count; i++)
            if (strcmp(c->pending_keys[i], v->key) == 0) { v->value = c->pending_values[i]; return true; }
        v->value = NULL;
        return false;
    }
    case RETRO_ENVIRONMENT_SET_VARIABLE: {
        const struct retro_variable *v = (const struct retro_variable *)data;
        if (!v) return true;                       // asking whether the call is supported
        if (!v->key || !v->value) return false;
        option_t *o = find_option(c, v->key);
        if (!o || !option_allows(o, v->value)) return false;
        free(o->value);
        o->value = dup_string(v->value);
        c->options_dirty = true;
        return true;
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
        *(bool *)data = c->options_dirty;
        c->options_dirty = false;
        return true;
    case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME:
    case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
    case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:
    case RETRO_ENVIRONMENT_SET_SUBSYSTEM_INFO:
    case RETRO_ENVIRONMENT_SET_MEMORY_MAPS:
    case RETRO_ENVIRONMENT_SET_SUPPORT_ACHIEVEMENTS:
    case RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL:
    case RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS:
    case RETRO_ENVIRONMENT_SET_MINIMUM_AUDIO_LATENCY:
    case RETRO_ENVIRONMENT_SET_AUDIO_BUFFER_STATUS_CALLBACK:
    case RETRO_ENVIRONMENT_SET_FASTFORWARDING_OVERRIDE:
        return true;
    case RETRO_ENVIRONMENT_SET_CONTENT_INFO_OVERRIDE: {
        const struct retro_system_content_info_override *o = (const struct retro_system_content_info_override *)data;
        if (!o) return true;                       // asking whether the call is supported
        for (; o->extensions; o++) {
            if (o->need_fullpath) continue;
            size_t have = c->memory_extensions ? strlen(c->memory_extensions) : 0;
            char *joined = (char *)malloc(have + strlen(o->extensions) + 2);
            if (!joined) break;
            if (have) { memcpy(joined, c->memory_extensions, have); joined[have] = '|'; }
            strcpy(joined + (have ? have + 1 : 0), o->extensions);
            free(c->memory_extensions);
            c->memory_extensions = joined;
        }
        return true;
    }
    case RETRO_ENVIRONMENT_GET_GAME_INFO_EXT:
        if (!c->has_ext) return false;
        *(const struct retro_game_info_ext **)data = &c->ext;
        return true;
    case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
        return true;
    case RETRO_ENVIRONMENT_GET_INPUT_MAX_USERS:
        *(unsigned *)data = 4;
        return true;
    case RETRO_ENVIRONMENT_GET_INPUT_DEVICE_CAPABILITIES:
        *(uint64_t *)data = (1u << RETRO_DEVICE_JOYPAD) | (1u << RETRO_DEVICE_ANALOG);
        return true;
    case RETRO_ENVIRONMENT_GET_LANGUAGE:
        *(unsigned *)data = RETRO_LANGUAGE_ENGLISH;
        return true;
    case RETRO_ENVIRONMENT_GET_USERNAME:
        *(const char **)data = "Player";
        return true;
    case RETRO_ENVIRONMENT_GET_MESSAGE_INTERFACE_VERSION:
        *(unsigned *)data = 1;
        return true;
    case RETRO_ENVIRONMENT_SET_MESSAGE: {
        const struct retro_message *m = (const struct retro_message *)data;
        if (m && m->msg) host_log(c, RETRO_LOG_INFO, "Core says: %s", m->msg);
        return true;
    }
    case RETRO_ENVIRONMENT_SET_MESSAGE_EXT: {
        const struct retro_message_ext *m = (const struct retro_message_ext *)data;
        if (m && m->msg) host_log(c, RETRO_LOG_INFO, "Core says: %s", m->msg);
        return true;
    }
    case RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE:
        ((struct retro_rumble_interface *)data)->set_rumble_state = rumble_set;
        return true;
    case RETRO_ENVIRONMENT_GET_PERF_INTERFACE: {
        struct retro_perf_callback *p = (struct retro_perf_callback *)data;
        p->get_time_usec = perf_time_usec;
        p->get_cpu_features = perf_cpu_features;
        p->get_perf_counter = perf_counter;
        p->perf_register = perf_register;
        p->perf_start = perf_start;
        p->perf_stop = perf_stop;
        p->perf_log = perf_log;
        return true;
    }
    case RETRO_ENVIRONMENT_GET_FASTFORWARDING:
        *(bool *)data = c->fast_forward;
        return true;
    case RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE: {
        int flags = (c->want_video ? 1 : 0) | (c->want_audio ? 2 : 0);
        if (!c->want_video && !c->want_audio) flags |= 4 | 8;    // fast save states, hard-disable audio
        *(int *)data = flags;
        return true;
    }
    case RETRO_ENVIRONMENT_GET_THROTTLE_STATE: {
        struct retro_throttle_state *t = (struct retro_throttle_state *)data;
        t->mode = c->fast_forward ? RETRO_THROTTLE_FAST_FORWARD : RETRO_THROTTLE_VSYNC;
        t->rate = c->fast_forward ? 0.0f : (float)c->av.timing.fps;
        return true;
    }
    case RETRO_ENVIRONMENT_GET_SAVESTATE_CONTEXT:
        *(int *)data = RETRO_SAVESTATE_CONTEXT_NORMAL;
        return true;
    // No executable memory, ever. Cores that ask are told so and stay on their interpreters.
    case RETRO_ENVIRONMENT_GET_JIT_CAPABLE:
        *(bool *)data = false;
        return true;
    case RETRO_ENVIRONMENT_SET_GEOMETRY: {
        const struct retro_game_geometry *g = (const struct retro_game_geometry *)data;
        c->av.geometry.base_width = g->base_width;
        c->av.geometry.base_height = g->base_height;
        c->av.geometry.aspect_ratio = g->aspect_ratio;
        if (c->cb.av_changed) c->cb.av_changed(c->cb.user, &c->av);
        return true;
    }
    case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO:
        c->av = *(const struct retro_system_av_info *)data;
        if (c->cb.av_changed) c->cb.av_changed(c->cb.user, &c->av);
        return true;
    case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER:
        *(unsigned *)data = c->cb.preferred_hw_context;
        return c->cb.preferred_hw_context != RETRO_HW_CONTEXT_NONE;
    case RETRO_ENVIRONMENT_SET_HW_RENDER: {
        struct retro_hw_render_callback *hw = (struct retro_hw_render_callback *)data;
        if (!hw || hw->context_type == RETRO_HW_CONTEXT_NONE) { c->hw_active = false; return true; }
        if (!c->cb.hw_prepare || !c->cb.hw_prepare(c->cb.user, hw)) return false;
        hw->get_current_framebuffer = hw_get_framebuffer;
        hw->get_proc_address = hw_get_proc;
        c->hw = *hw;
        c->hw_active = true;
        return true;
    }
    case RETRO_ENVIRONMENT_SET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE:
        if (c->cb.hw_negotiation) { c->cb.hw_negotiation(c->cb.user, data); return true; }
        return false;
    case RETRO_ENVIRONMENT_GET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE_SUPPORT: {
        struct retro_hw_render_context_negotiation_interface *n = (struct retro_hw_render_context_negotiation_interface *)data;
        if (n && n->interface_type == RETRO_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE_VULKAN && c->cb.hw_negotiation) {
            n->interface_version = 1;
            return true;
        }
        return false;
    }
    case RETRO_ENVIRONMENT_GET_HW_RENDER_INTERFACE: {
        const void *iface = c->cb.hw_interface ? c->cb.hw_interface(c->cb.user) : NULL;
        *(const void **)data = iface;
        return iface != NULL;
    }
    case RETRO_ENVIRONMENT_SET_HW_SHARED_CONTEXT:
        return true;
    case RETRO_ENVIRONMENT_GET_DISK_CONTROL_INTERFACE_VERSION:
        *(unsigned *)data = 1;
        return true;
    case RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE: {
        const struct retro_disk_control_callback *d = (const struct retro_disk_control_callback *)data;
        memset(&c->disk, 0, sizeof c->disk);
        c->disk.set_eject_state = d->set_eject_state;
        c->disk.get_eject_state = d->get_eject_state;
        c->disk.get_image_index = d->get_image_index;
        c->disk.set_image_index = d->set_image_index;
        c->disk.get_num_images = d->get_num_images;
        c->disk.replace_image_index = d->replace_image_index;
        c->disk.add_image_index = d->add_image_index;
        c->disk_ext = true;
        return true;
    }
    case RETRO_ENVIRONMENT_SET_DISK_CONTROL_EXT_INTERFACE:
        c->disk = *(const struct retro_disk_control_ext_callback *)data;
        c->disk_ext = true;
        return true;
    default:
        return false;
    }
}

// ---- Core callbacks --------------------------------------------------------------------------------------------

static void video_refresh(const void *data, unsigned width, unsigned height, size_t pitch) {
    rh_core *c = g_core;
    if (!c || !c->cb.video) return;
    bool hardware = data == RETRO_HW_FRAME_BUFFER_VALID;
    bool dupe = data == NULL;
    c->cb.video(c->cb.user, (hardware || dupe) ? NULL : data, width, height, pitch, c->format, dupe, hardware);
}

static size_t audio_batch(const int16_t *data, size_t frames) {
    rh_core *c = g_core;
    if (c && c->cb.audio && c->want_audio && data && frames) c->cb.audio(c->cb.user, data, frames);
    return frames;
}

static void audio_sample(int16_t left, int16_t right) {
    int16_t pair[2] = { left, right };
    audio_batch(pair, 1);
}

static void input_poll(void) {}

static int16_t input_state(unsigned port, unsigned device, unsigned index, unsigned id) {
    rh_core *c = g_core;
    if (!c || !c->cb.input) return 0;
    return c->cb.input(c->cb.user, port, device, index, id);
}

// ---- Loading ---------------------------------------------------------------------------------------------------

#define RH_SYMBOL(name) \
    do { *(void **)&c->name = dlsym(c->handle, #name); \
         if (!c->name) { snprintf(error, error_size, "The core is missing %s.", #name); rh_close(c); return NULL; } } while (0)

rh_core *rh_open(const char *library_path, const rh_callbacks *callbacks, const char *system_dir,
                 const char *save_dir, char *error, size_t error_size) {
    if (error && error_size) error[0] = 0;
    char scratch[8];
    if (!error) { error = scratch; error_size = sizeof scratch; }
    if (g_core) { snprintf(error, error_size, "Another core is still loaded."); return NULL; }
    rh_core *c = (rh_core *)calloc(1, sizeof *c);
    if (!c) return NULL;
    if (callbacks) c->cb = *callbacks;
    c->system_dir = dup_string(system_dir);
    c->save_dir = dup_string(save_dir);
    c->format = RETRO_PIXEL_FORMAT_0RGB1555;
    c->want_video = c->want_audio = true;
    c->handle = dlopen(library_path, RTLD_NOW | RTLD_LOCAL);
    if (!c->handle) {
        snprintf(error, error_size, "Couldn't load the core: %s", dlerror());
        rh_close(c);
        return NULL;
    }
    RH_SYMBOL(retro_init); RH_SYMBOL(retro_deinit); RH_SYMBOL(retro_api_version);
    RH_SYMBOL(retro_get_system_info); RH_SYMBOL(retro_get_system_av_info); RH_SYMBOL(retro_set_environment);
    RH_SYMBOL(retro_set_video_refresh); RH_SYMBOL(retro_set_audio_sample); RH_SYMBOL(retro_set_audio_sample_batch);
    RH_SYMBOL(retro_set_input_poll); RH_SYMBOL(retro_set_input_state); RH_SYMBOL(retro_set_controller_port_device);
    RH_SYMBOL(retro_reset); RH_SYMBOL(retro_run); RH_SYMBOL(retro_serialize_size); RH_SYMBOL(retro_serialize);
    RH_SYMBOL(retro_unserialize); RH_SYMBOL(retro_load_game); RH_SYMBOL(retro_unload_game);
    RH_SYMBOL(retro_get_memory_data); RH_SYMBOL(retro_get_memory_size);
    // Optional: a core without cheats simply doesn't get any.
    *(void **)&c->retro_cheat_reset = dlsym(c->handle, "retro_cheat_reset");
    *(void **)&c->retro_cheat_set = dlsym(c->handle, "retro_cheat_set");
    if (c->retro_api_version() != RETRO_API_VERSION) {
        snprintf(error, error_size, "The core speaks a different libretro version.");
        rh_close(c);
        return NULL;
    }
    g_core = c;
    // The order matters: some cores (Mesen) only create what the other callbacks attach to inside retro_init.
    c->retro_set_environment(environment);
    c->retro_init();
    c->initialized = true;
    c->retro_set_video_refresh(video_refresh);
    c->retro_set_audio_sample(audio_sample);
    c->retro_set_audio_sample_batch(audio_batch);
    c->retro_set_input_poll(input_poll);
    c->retro_set_input_state(input_state);
    c->retro_get_system_info(&c->info);
    return c;
}

void rh_close(rh_core *c) {
    if (!c) return;
    if (c->loaded) rh_unload(c);
    if (c->initialized && c->retro_deinit) c->retro_deinit();
    if (g_core == c) g_core = NULL;
    if (c->handle) dlclose(c->handle);
    clear_options(c);
    for (unsigned i = 0; i < c->pending_count; i++) { free(c->pending_keys[i]); free(c->pending_values[i]); }
    free(c->system_dir);
    free(c->save_dir);
    free(c->content_path);
    free(c->memory_extensions);
    free(c->ext_dir); free(c->ext_name); free(c->ext_ext);
    free(c);
}

const char *rh_name(const rh_core *c) { return c && c->info.library_name ? c->info.library_name : ""; }
const char *rh_version(const rh_core *c) { return c && c->info.library_version ? c->info.library_version : ""; }
const char *rh_extensions(const rh_core *c) { return c && c->info.valid_extensions ? c->info.valid_extensions : ""; }
bool rh_needs_path(const rh_core *c) { return c && c->info.need_fullpath; }

static bool in_list(const char *list, const char *ext) {
    if (!list || !ext || !*ext) return false;
    size_t n = strlen(ext);
    for (const char *p = list; *p;) {
        const char *end = strchr(p, '|');
        size_t len = end ? (size_t)(end - p) : strlen(p);
        if (len == n && strncasecmp(p, ext, n) == 0) return true;
        if (!end) break;
        p = end + 1;
    }
    return false;
}

bool rh_takes_memory(const rh_core *c, const char *extension) {
    if (!c) return false;
    if (!c->info.need_fullpath) return true;
    return in_list(c->memory_extensions, extension);
}
bool rh_loaded(const rh_core *c) { return c && c->loaded; }

static bool finish_load(rh_core *c, const struct retro_game_info *game) {
    c->hw_active = false;
    if (!c->retro_load_game(game)) {
        host_log(c, RETRO_LOG_ERROR, "%s refused the game.", rh_name(c));
        return false;
    }
    c->loaded = true;
    c->retro_get_system_av_info(&c->av);
    for (unsigned port = 0; port < 4; port++) c->retro_set_controller_port_device(port, RETRO_DEVICE_JOYPAD);
    return true;
}

bool rh_load_memory(rh_core *c, const char *name, const void *data, size_t size) {
    if (!c || c->loaded || !name) return false;
    free(c->content_path);
    // Cores still want a plausible path for naming saves, so the game "lives" in the save folder.
    size_t n = strlen(c->save_dir ? c->save_dir : "") + strlen(name) + 2;
    c->content_path = (char *)malloc(n);
    snprintf(c->content_path, n, "%s/%s", c->save_dir ? c->save_dir : "", name);
    free(c->ext_dir); free(c->ext_name); free(c->ext_ext);
    c->ext_dir = dup_string(c->save_dir ? c->save_dir : "");
    const char *dot = strrchr(name, '.');
    c->ext_name = dup_string(name);
    if (dot && c->ext_name) c->ext_name[dot - name] = 0;
    c->ext_ext = dup_string(dot ? dot + 1 : "");
    for (char *p = c->ext_ext; p && *p; p++) if (*p >= 'A' && *p <= 'Z') *p = (char)(*p + 32);
    memset(&c->ext, 0, sizeof c->ext);
    c->ext.full_path = NULL;
    c->ext.archive_path = c->content_path;
    c->ext.archive_file = name;
    c->ext.dir = c->ext_dir;
    c->ext.name = c->ext_name;
    c->ext.ext = c->ext_ext;
    c->ext.data = data;
    c->ext.size = size;
    c->ext.file_in_archive = true;
    c->ext.persistent_data = true;
    c->has_ext = true;
    struct retro_game_info game = { c->content_path, data, size, NULL };
    bool ok = finish_load(c, &game);
    if (!ok) c->has_ext = false;
    return ok;
}

bool rh_load_file(rh_core *c, const char *path) {
    if (!c || c->loaded) return false;
    c->has_ext = false;
    free(c->content_path);
    c->content_path = dup_string(path);
    struct retro_game_info game = { c->content_path, NULL, 0, NULL };
    return finish_load(c, &game);
}

void rh_unload(rh_core *c) {
    if (!c || !c->loaded) return;
    c->retro_unload_game();
    c->loaded = false;
    c->hw_active = false;
    c->disk_ext = false;
}

void rh_av_info(const rh_core *c, struct retro_system_av_info *out) { if (c && out) *out = c->av; }

void rh_set_controller(rh_core *c, unsigned port, unsigned device) {
    if (c && c->loaded) c->retro_set_controller_port_device(port, device);
}

void rh_run(rh_core *c) { if (c && c->loaded) c->retro_run(); }
void rh_reset(rh_core *c) { if (c && c->loaded) c->retro_reset(); }

void rh_cheats_clear(rh_core *c) { if (c && c->loaded && c->retro_cheat_reset) c->retro_cheat_reset(); }

bool rh_cheat_set(rh_core *c, unsigned index, bool enabled, const char *code) {
    if (!c || !c->loaded || !c->retro_cheat_set) return false;
    c->retro_cheat_set(index, enabled, code);
    return true;
}

bool rh_supports_cheats(rh_core *c) { return c && c->retro_cheat_set != NULL; }

void rh_set_output(rh_core *c, bool video, bool audio, bool fast_forward) {
    if (!c) return;
    c->want_video = video;
    c->want_audio = audio;
    c->fast_forward = fast_forward;
}

size_t rh_state_size(rh_core *c) { return (c && c->loaded) ? c->retro_serialize_size() : 0; }
bool rh_save_state(rh_core *c, void *buffer, size_t size) { return c && c->loaded && c->retro_serialize(buffer, size); }
bool rh_load_state(rh_core *c, const void *buffer, size_t size) { return c && c->loaded && c->retro_unserialize(buffer, size); }

void *rh_memory(rh_core *c, unsigned id, size_t *size) {
    if (size) *size = 0;
    if (!c || !c->loaded) return NULL;
    void *data = c->retro_get_memory_data(id);
    size_t n = c->retro_get_memory_size(id);
    if (!data || !n) return NULL;
    if (size) *size = n;
    return data;
}

bool rh_uses_hardware(const rh_core *c) { return c && c->hw_active; }
const struct retro_hw_render_callback *rh_hw_request(const rh_core *c) { return (c && c->hw_active) ? &c->hw : NULL; }
void rh_hw_context_ready(rh_core *c) { if (c && c->hw_active && c->hw.context_reset) c->hw.context_reset(); }
void rh_hw_context_lost(rh_core *c) { if (c && c->hw_active && c->hw.context_destroy) c->hw.context_destroy(); }

unsigned rh_disk_count(rh_core *c) { return (c && c->disk_ext && c->disk.get_num_images) ? c->disk.get_num_images() : 0; }
unsigned rh_disk_index(rh_core *c) { return (c && c->disk_ext && c->disk.get_image_index) ? c->disk.get_image_index() : 0; }

bool rh_disk_change(rh_core *c, unsigned index) {
    if (!c || !c->disk_ext || !c->disk.set_eject_state || !c->disk.set_image_index) return false;
    if (index >= rh_disk_count(c)) return false;
    if (!c->disk.set_eject_state(true)) return false;
    bool ok = c->disk.set_image_index(index);
    c->disk.set_eject_state(false);
    return ok;
}

// ---- Pixels ----------------------------------------------------------------------------------------------------

void rh_to_bgra(const void *src, unsigned width, unsigned height, size_t pitch, enum retro_pixel_format format,
                uint32_t *dst, size_t dst_pitch) {
    const uint8_t *row = (const uint8_t *)src;
    uint8_t *out_row = (uint8_t *)dst;
    for (unsigned y = 0; y < height; y++, row += pitch, out_row += dst_pitch) {
        uint32_t *out = (uint32_t *)out_row;
        if (format == RETRO_PIXEL_FORMAT_XRGB8888) {
            const uint32_t *in = (const uint32_t *)row;
            for (unsigned x = 0; x < width; x++) out[x] = in[x] | 0xFF000000u;
        } else if (format == RETRO_PIXEL_FORMAT_RGB565) {
            const uint16_t *in = (const uint16_t *)row;
            for (unsigned x = 0; x < width; x++) {
                uint32_t p = in[x];
                uint32_t r = (p >> 11) & 0x1F, g = (p >> 5) & 0x3F, b = p & 0x1F;
                out[x] = 0xFF000000u | ((r << 3 | r >> 2) << 16) | ((g << 2 | g >> 4) << 8) | (b << 3 | b >> 2);
            }
        } else {
            const uint16_t *in = (const uint16_t *)row;
            for (unsigned x = 0; x < width; x++) {
                uint32_t p = in[x];
                uint32_t r = (p >> 10) & 0x1F, g = (p >> 5) & 0x1F, b = p & 0x1F;
                out[x] = 0xFF000000u | ((r << 3 | r >> 2) << 16) | ((g << 3 | g >> 2) << 8) | (b << 3 | b >> 2);
            }
        }
    }
}
