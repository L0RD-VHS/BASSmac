# Playlist and window refinements

BASSmac 0.6.9 adds FST module recognition, single-pass tracker playback, per-track durations, Select All, finite shuffled playback, a smooth seek thumb, magnetic detached playlists, animated playlist drawers, and display-aware window restoration. The release script packages source, updates the website and publishes GitHub releases from a single version number.

- FST uses BASS's native module decoder first; optional ARM64 FFmpeg with libopenmpt handles files BASS rejects.
- Tracker backward-jump stopping is enabled; intentional backward jumps can shorten certain modules. Repeat Playlist remains an explicit queue-level choice.
- Cmd+A selects the active playlist. Lengths are read asynchronously; unavailable lengths are shown as a dash.
- Drag either detached window to within 14 points of an edge to attach. Drag either to move both; hold Option while dragging to release the attachment.
- Main and detached window geometry is saved before close and restored relative to the original display when available.
- The seek thumb interpolates between decoder snapshots, without extra audio polling.
- The native AppKit build, named tracker files and physical multi-monitor behaviour still require testing on macOS.
