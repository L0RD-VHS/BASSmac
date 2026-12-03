#include "AudioBridge.h"
#include "NetworkCache.h"
#include "bass.h"
#include "tags.h"
#include "bassmidi.h"
#include <string.h>
#include <stdio.h>
#include <math.h>
#include <stddef.h>
#include <dispatch/dispatch.h>

/* Playback calls are serialized on the Swift audio worker. A separate serial
   metadata worker uses short-lived decode-only channels. */
static DWORD channel = 0;
static bool music = false;
static bool initialized = false;
static bool end_sync = false;
static int module_rate = 0, interpolation = 1, ramping = 1, amplification = 50, separation = 50;
static bool asynchronous_files = true;
static HFX effects[14] = {0};
static NetworkCache *file_cache = NULL;
static void (*end_callback)(uint32_t) = NULL;
void np_set_end_callback(void (*callback)(uint32_t)) { end_callback = callback; }
static void deliver_end(void *context) { if (end_callback) end_callback((uint32_t)(uintptr_t)context); }
static void CALLBACK ended(HSYNC sync, DWORD ch, DWORD data, void *user) {
    (void)sync; (void)ch; (void)data;
    dispatch_async_f(dispatch_get_main_queue(), user, deliver_end);
}
bool np_config(int buffer, int period, int threads, int device_period, int src, int rate, int interp, int ramp, int amp, int sep, bool stop) {
    if (initialized) return false;
    module_rate = rate; interpolation = interp; ramping = ramp; amplification = amp; separation = sep; (void)stop; /* Tracker modules always play through once. */
    bool ok = true;
    if (!BASS_SetConfig(BASS_CONFIG_BUFFER, buffer)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_UPDATEPERIOD, period)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_UPDATETHREADS, threads)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_DEV_PERIOD, device_period)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_SRC, src)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_DEV_NONSTOP, 0)) ok = false;
    return ok;
}

bool np_config_extra(bool async_files, int read_ahead_mb, int net_buffer, int net_prebuffer, int net_timeout) {
    if (initialized) return false;
    asynchronous_files = async_files;
    bool ok = true;
    if (!BASS_SetConfig(BASS_CONFIG_ASYNCFILE_BUFFER, (DWORD)read_ahead_mb * 1024 * 1024)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_NET_BUFFER, net_buffer)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_NET_PREBUF, net_prebuffer)) ok = false;
    if (!BASS_SetConfig(BASS_CONFIG_NET_TIMEOUT, net_timeout)) ok = false;
    return ok;
}
int np_device_count(void) {
    int n = 1; BASS_DEVICEINFO info;
    while (BASS_GetDeviceInfo(n, &info)) ++n;
    return n;
}
bool np_device_info(int index, char *name, size_t name_capacity, char *uid, size_t uid_capacity) {
    BASS_DEVICEINFO info;
    if (!BASS_GetDeviceInfo(index, &info) || !(info.flags & BASS_DEVICE_ENABLED)) return false;
    if (name && name_capacity) snprintf(name, name_capacity, "%s", info.name ? info.name : "");
    if (uid && uid_capacity) snprintf(uid, uid_capacity, "%s", info.driver ? info.driver : "");
    return true;
}
bool np_init_device(const char *uid, int rate, bool stereo) {
    if (initialized) return true;
    if (HIWORD(BASS_GetVersion()) != BASSVERSION) return false;
    int device = -1;
    if (uid && *uid) {
        BASS_DEVICEINFO info;
        for (int i = 1; BASS_GetDeviceInfo(i, &info); ++i) {
            if ((info.flags & BASS_DEVICE_ENABLED) && info.driver && strcmp(uid, info.driver) == 0) { device = i; break; }
        }
    }
    DWORD flags = (rate ? BASS_DEVICE_FREQ : 0) | (stereo ? BASS_DEVICE_STEREO : 0);
    initialized = BASS_Init(device, rate ? rate : 44100, flags, NULL, NULL) != 0;
    if (!initialized && (device != -1 || rate != 0 || stereo)) {
        initialized = BASS_Init(-1, 44100, 0, NULL, NULL) != 0;
    }
    if (initialized) TAGS_SetUTF8(1);
    return initialized;
}
bool np_midi_config(const char *font_path, int voices) {
    bool ok = BASS_SetConfig(BASS_CONFIG_MIDI_VOICES, voices) != 0;
    if (font_path && *font_path && !BASS_SetConfigPtr(BASS_CONFIG_MIDI_DEFFONT, font_path)) ok = false;
    return ok;
}
bool np_select_device(uint32_t device) { return BASS_SetDevice(device) != 0; }
int np_version(void) { return (int)BASS_GetVersion(); }
uint32_t np_metadata_device(void) { return BASS_GetDevice(); }
static void copy_tag(char *dest, size_t capacity, const char *tag) {
    if (dest && capacity) snprintf(dest, capacity, "%s", tag ? tag : "");
}
/* TAGS_Read's result is copied before the next call. All tag reads are made
   on one worker, which is drained before BASS_Free. No playback is started. */
bool np_read_metadata(const char *path, uint32_t device, char *artist, size_t artist_capacity, char *title, size_t title_capacity, double *duration) {
    if (duration) *duration = -1;
    copy_tag(artist, artist_capacity, NULL);
    copy_tag(title, title_capacity, NULL);
    if (!BASS_SetDevice(device)) return false;
    DWORD decoder = BASS_StreamCreateFile(0, path, 0, 0, BASS_STREAM_DECODE);
    if (decoder) {
        copy_tag(artist, artist_capacity, TAGS_Read(decoder, "%ARTI"));
        copy_tag(title, title_capacity, TAGS_Read(decoder, "%TITL"));
        if (duration) {
            QWORD length = BASS_ChannelGetLength(decoder, BASS_POS_BYTE);
            if (length != (QWORD)-1) *duration = BASS_ChannelBytes2Seconds(decoder, length);
        }
        BASS_StreamFree(decoder);
        return true;
    }
    /* Tracker byte length is available only with a prescan. This runs on the
       existing background metadata worker, never on the AppKit thread. */
    DWORD flags = BASS_MUSIC_DECODE | (duration ? BASS_MUSIC_PRESCAN : 0);
    flags |= BASS_MUSIC_STOPBACK;
    decoder = BASS_MusicLoad(0, path, 0, 0, flags, module_rate == 0 ? 1 : module_rate);
    if (!decoder) return false;
    copy_tag(artist, artist_capacity, BASS_ChannelGetTags(decoder, BASS_TAG_MUSIC_AUTH));
    copy_tag(title, title_capacity, BASS_ChannelGetTags(decoder, BASS_TAG_MUSIC_NAME));
    if (duration) {
        QWORD length = BASS_ChannelGetLength(decoder, BASS_POS_BYTE);
        if (length != (QWORD)-1) *duration = BASS_ChannelBytes2Seconds(decoder, length);
    }
    BASS_MusicFree(decoder);
    return true;
}
uint32_t np_plugin(const char *path) {
    return initialized ? BASS_PluginLoad(path, 0) : 0;
}
void np_close(void) {
    if (channel) { if (music) BASS_MusicFree(channel); else BASS_StreamFree(channel); }
    nc_destroy(file_cache); file_cache = NULL;
    channel = 0; music = false; end_sync = false; memset(effects, 0, sizeof(effects));
}
void np_shutdown(void) {
    np_close();
    if (initialized) { BASS_PluginFree(0); BASS_Free(); initialized = false; }
}
static void CALLBACK cache_close(void *user) { nc_cancel(user); }
static QWORD CALLBACK cache_len(void *user) { return nc_length(user); }
static DWORD CALLBACK cache_read(void *data, DWORD size, void *user) { size_t n = nc_read(user, data, size); return n ? (DWORD)n : (DWORD)-1; }
static BOOL CALLBACK cache_seek(QWORD offset, void *user) { return nc_seek(user, offset); }
uint64_t np_cached_bytes(void) { return file_cache ? nc_cached(file_cache) : 0; }
bool np_open(const char *path, uint32_t token, int disk_cache_mb, int cache_rate_mb) {
    if (!initialized) return false;
    np_close();
    bool remote = strncmp(path, "http://", 7) == 0 || strncmp(path, "https://", 8) == 0 || strncmp(path, "ftp://", 6) == 0;
    DWORD file_flags = BASS_SAMPLE_FLOAT | (asynchronous_files ? BASS_ASYNCFILE : 0);
    if (!remote && disk_cache_mb > 0) {
        file_cache = nc_create(path, (uint64_t)disk_cache_mb * 1024 * 1024, (uint32_t)cache_rate_mb * 1024 * 1024);
        if (file_cache) {
            BASS_FILEPROCS procs = { cache_close, cache_len, cache_read, cache_seek };
            channel = BASS_StreamCreateFileUser(STREAMFILE_NOBUFFER, file_flags, &procs, file_cache);
            if (!channel) { nc_destroy(file_cache); file_cache = NULL; }
        }
    }
    if (!channel) channel = remote ? BASS_StreamCreateURL(path, 0, BASS_SAMPLE_FLOAT, NULL, NULL) : BASS_StreamCreateFile(0, path, 0, 0, file_flags);
    if (!channel && !remote) {
        DWORD flags = BASS_SAMPLE_FLOAT | BASS_MUSIC_PRESCAN;
        if (interpolation == 0) flags |= BASS_MUSIC_NONINTER;
        if (interpolation == 2) flags |= BASS_MUSIC_SINCINTER;
        if (ramping == 1) flags |= BASS_MUSIC_RAMP;
        if (ramping == 2) flags |= BASS_MUSIC_RAMPS;
        flags |= BASS_MUSIC_STOPBACK;
        channel = BASS_MusicLoad(0, path, 0, 0, flags, module_rate == 0 ? 1 : module_rate);
        music = channel != 0;
        if (music) {
            BASS_ChannelSetAttribute(channel, BASS_ATTRIB_MUSIC_AMPLIFY, (float)amplification);
            BASS_ChannelSetAttribute(channel, BASS_ATTRIB_MUSIC_PANSEP, (float)separation);
        }
    }
    if (channel) {
        /* Playlist repeat belongs to the queue, not the decoder. */
        BASS_ChannelFlags(channel, music ? BASS_MUSIC_STOPBACK : 0, BASS_SAMPLE_LOOP | (music ? BASS_MUSIC_STOPBACK : 0));
        end_sync = BASS_ChannelSetSync(channel, BASS_SYNC_END, 0, ended, (void *)(uintptr_t)token) != 0;
    }
    return channel != 0;
}
bool np_play(void) { bool ok = channel && BASS_ChannelPlay(channel, 0); if (ok) nc_start(file_cache); return ok; }
bool np_pause(void) { return channel && BASS_ChannelPause(channel); }
static double seconds(QWORD bytes) {
    if (!channel || bytes == (QWORD)-1) return -1;
    return BASS_ChannelBytes2Seconds(channel, bytes);
}
double np_duration(void) { return channel ? seconds(BASS_ChannelGetLength(channel, BASS_POS_BYTE)) : -1; }
double np_position(void) { return channel ? seconds(BASS_ChannelGetPosition(channel, BASS_POS_BYTE)) : -1; }
bool np_seek(double s) {
    if (!channel || !isfinite(s) || s < 0) return false;
    QWORD bytes = BASS_ChannelSeconds2Bytes(channel, s);
    return bytes != (QWORD)-1 && BASS_ChannelSetPosition(channel, bytes, BASS_POS_BYTE);
}
int np_state(void) { return channel ? (int)BASS_ChannelIsActive(channel) : 0; }
bool np_set_volume(float value) { return channel && BASS_ChannelSetAttribute(channel, BASS_ATTRIB_VOL, value); }
int np_error(void) { return BASS_ErrorGetCode(); }

bool np_has_end_sync(void) { return end_sync; }
float np_cpu(void) { return initialized ? BASS_GetCPU() : -1; }
int np_output_rate(void) { BASS_INFO i; return initialized && BASS_GetInfo(&i) ? (int)i.freq : -1; }
int np_device_period(void) { BASS_INFO i; return initialized && BASS_GetInfo(&i) ? (int)i.minbuf : -1; }
int np_device_latency(void) { BASS_INFO i; return initialized && BASS_GetInfo(&i) ? (int)i.latency : -1; }

// All effects are opt-in. The native parametric EQ and supported DX8 emulation
// are applied only to the current playback channel, never metadata decoders.
static bool set_effect(int slot, DWORD kind, void *params) {
    HFX fx = BASS_ChannelSetFX(channel, kind, 10 - slot);
    if (!fx) return false;
    if (!BASS_FXSetParameters(fx, params)) { BASS_ChannelRemoveFX(channel, fx); return false; }
    effects[slot] = fx; return true;
}
bool np_effects(bool eq_enabled, const double *gains, double pan, double chorus, double echo, double echo_delay, double echo_feedback, double flanger, double distortion, double reverb, double reverb_time) {
    if (!channel) return true;
    for (int i = 0; i < 14; ++i) if (effects[i]) { BASS_ChannelRemoveFX(channel, effects[i]); effects[i] = 0; }
    bool ok = true;
    // PAN is only applicable to mono/stereo, so don't warn for default pan on multichannel.
    if (!BASS_ChannelSetAttribute(channel, BASS_ATTRIB_PAN, (float)pan) && pan != 0) ok = false;
    BASS_CHANNELINFO ci;
    if (eq_enabled && gains && BASS_ChannelGetInfo(channel, &ci)) {
        const float frequencies[] = {60,120,250,500,1000,2000,4000,8000,16000};
        for (int i=0; i<9; ++i) if (gains[i] != 0 && frequencies[i] < ci.freq * 0.5f) {
            BASS_DX8_PARAMEQ p = { frequencies[i], 12, (float)gains[i] };
            if (!set_effect(i, BASS_FX_DX8_PARAMEQ, &p)) ok = false;
        }
    }
    if (chorus > 0) { BASS_DX8_CHORUS p = {(float)chorus,10,25,1.1f,1,16,BASS_DX8_PHASE_90}; if (!set_effect(9,BASS_FX_DX8_CHORUS,&p)) ok = false; }
    if (echo > 0) { BASS_DX8_ECHO p = {(float)echo,(float)echo_feedback,(float)echo_delay,(float)echo_delay,0}; if (!set_effect(10,BASS_FX_DX8_ECHO,&p)) ok = false; }
    if (flanger > 0) { BASS_DX8_FLANGER p = {(float)flanger,100,-50,.25f,1,2,BASS_DX8_PHASE_ZERO}; if (!set_effect(11,BASS_FX_DX8_FLANGER,&p)) ok = false; }
    if (distortion > 0) { BASS_DX8_DISTORTION p = {-18,(float)distortion,2400,2400,8000}; if (!set_effect(12,BASS_FX_DX8_DISTORTION,&p)) ok = false; }
    if (reverb > -96) { BASS_DX8_REVERB p = {0,(float)reverb,(float)reverb_time,.5f}; if (!set_effect(13,BASS_FX_DX8_REVERB,&p)) ok = false; }
    return ok;
}
