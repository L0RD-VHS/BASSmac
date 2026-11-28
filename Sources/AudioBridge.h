#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

bool np_config(int buffer, int period, int threads, int device_period, int src, int module_rate, int interpolation, int ramping, int amplification, int separation, bool stop_back);
bool np_config_extra(bool async_files, int read_ahead_mb, int net_buffer, int net_prebuffer, int net_timeout);
bool np_init_device(const char *uid, int rate, bool stereo);
int np_device_count(void);
bool np_device_info(int index, char *name, size_t name_capacity, char *uid, size_t uid_capacity);
bool np_midi_config(const char *font_path, int voices);
bool np_select_device(uint32_t device);
bool np_effects(bool eq_enabled, const double *gains, double pan, double chorus, double echo, double echo_delay, double echo_feedback, double flanger, double distortion, double reverb, double reverb_time);
int np_version(void);
uint32_t np_metadata_device(void);
bool np_read_metadata(const char *path, uint32_t device, char *artist, size_t artist_capacity, char *title, size_t title_capacity, double *duration);
void np_shutdown(void);
uint32_t np_plugin(const char *path);
void np_set_end_callback(void (*callback)(uint32_t));
bool np_open(const char *path, uint32_t token, int disk_cache_mb, int cache_rate_mb);
uint64_t np_cached_bytes(void);
bool np_has_end_sync(void);
bool np_play(void);
bool np_pause(void);
void np_close(void);
bool np_seek(double seconds);
double np_duration(void);
double np_position(void);
int np_state(void);
bool np_set_volume(float value);
int np_error(void);
float np_cpu(void);
int np_output_rate(void);
int np_device_period(void);
int np_device_latency(void);

bool np_hotkeys_init(void (*callback)(uint32_t));
int np_hotkey_register(uint32_t id, uint32_t key, uint32_t modifiers);
void np_hotkeys_clear(void);
void np_hotkeys_shutdown(void);
