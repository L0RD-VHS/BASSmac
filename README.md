# BASSmac 0.6.10

An experimental lightweight ARM64 macOS audio player inspired by XMPlay, built with Swift, AppKit, C and the BASS audio SDK. No Wine, Rosetta, Electron or skin engine. Minimum deployment target: macOS 12. This release has not yet been compiled or run with the macOS SDK.

## 0.6.10 One-way magnetic playlist windows

- Moving the main window carries the detached playlist only when magnetically attached. Moving the playlist never moves the main player. Drag the playlist freely and release within 14 pt of an edge to attach, or away from the player to detach. Option-drag can suppress snapping even when close. Existing position and attachment preferences remain compatible.
- The playlist is not acquired when an unattached main window moves close to it. A temporary mouse-release timer is active only during a playlist drag; there is no additional idle or playback timer.

## 0.6.9 Playlist and window refinements

- Recognizes `.fst` tracker files (including multichannel MOD files with this extension). BASS probes their actual content; if it rejects a file, an already configured native ARM64 FFmpeg with the `libopenmpt` demuxer can decode it to temporary PCM. No Windows plugin or new mandatory runtime is bundled. Fallback conversion may take time and its duration may not be known until playback. FST files are not guaranteed compatible merely because of their extension. If needed, install FFmpeg via `brew install ffmpeg` and verify `ffmpeg -demuxers | grep libopenmpt`.
- Tracker playback and its duration scan use `BASS_MUSIC_STOPBACK`; channel looping is explicitly disabled. This handles backward-jump loops, but may shorten modules that intentionally jump backwards in their arrangements. Queue-level Repeat Playlist is independent. With repeat disabled, sequential and shuffled playback stop at queue exhaustion and select the first row; the next Play starts it at zero. Shuffle visits distinct rows once per cycle; queue edits or explicitly starting a track start a fresh cycle.
- Cmd+A selects every track in the visible playlist. Each row has a fixed, right-aligned length column. `…` means pending, `—` means unavailable. Existing asynchronous metadata scanning is reused. A small legacy scrollbar stays visible rather than using fading overlay indicators.
- Detached playlist windows snap to any player edge when within 14 pt and overlapping by at least 32 pt. In 0.6.10 the attachment is one-way: the playlist follows the player but never moves it. Attachment and both window positions persist across launches. The main window keeps its top-left anchor when expanding/collapsing the embedded playlist, with native window-size animation (Reduce Motion disables it).
- Window restoration records the display ID and display-relative top-left alongside absolute coordinates. Close captures geometry before AppKit can reposition the closing window. If the original monitor is missing, the window returns to a usable visible location; actual multiple-display Spaces behaviour requires macOS testing.
- Seek thumb interpolates at up to 30 Hz using the last confirmed position and monotonic clock. No extra BASS calls, no animation while seeking, paused, stalled, stopped, hidden, or Reduce Motion is on. Extrapolation is bounded to just over one foreground polling period. Confirmed audio position remains authoritative for bookmarks.

### Publish a release and update GitHub Pages

The included `docs/` folder is the website from the previous release, updated with version and release notes. The original source-download link is kept local to the site, so the website works even for pre-releases. Use one GitHub clone with `main` and Pages configured to **Deploy from a branch → main → /docs**.

1. Clone the existing BASSmac repository using GitHub Desktop. Copy the new source files into the root of that clone; retain `.git`, any custom website configuration/CNAME and your local build cache. Do not copy SDK binaries into Git.
2. For each new release set `CFBundleShortVersionString` and increment `CFBundleVersion` in `Info.plist`. Edit `RELEASE_NOTES.md` (title, one summary paragraph, then details).
3. Run `./release.sh --prepare` to regenerate the source ZIP and `docs/index.html` / local download, with no network or Git changes. The ZIP excludes SDKs, fonts, compiled apps, cache files and nested release ZIPs. To test and build separately, run `./test.sh` and `./build.sh` on your Apple Silicon Mac.
4. Review the changes in GitHub Desktop, commit to main, then Push origin. Existing Pages deployment picks up the pushed docs automatically. In the GitHub website's Releases section, create the matching tag and pre-release, use the contents of `RELEASE_NOTES.md` and attach the source ZIP from `dist/`.
5. Optionally run `./release.sh --prepare --binary` to test, build and include a locally signed ARM64 app ZIP after confirming your redistribution rights for BASS and the bundled add-ons. This is not an Apple-notarized build; do not present it as such. Nothing is pushed in prepare mode.

The existing opt-in CLI publishing mode remains available for users who prefer it. GitHub Desktop does not require `gh`. Website styling and `docs/config.js` remain unchanged during release preparation. The script does not change your personal GitHub Pages redirect or repository settings.

## 0.6.8 Playback resume, rotary volume and Touch Bar scrubber

- Save the last selected playlist occurrence and last confirmed decoder position. Startup restores the title and saved times but does not start audio automatically; press Play (including the media or Touch Bar command) to resume. A deliberate Stop resets the position, choosing another track starts it at the beginning, and clearing the playlist removes the bookmark. The bookmark follows internal insertion/reordering; it is validated against the saved playlist on launch. Internet streams reconnect rather than attempt to restore an arbitrary seek. Missing, changed or non-seekable files cannot always resume; a rejected resume seek falls back to the beginning.
- Checkpoint updates are throttled to 15 seconds during playback; track changes, pauses, completed seeks, playlist edits and normal exit save immediately. Hidden playback uses a slow checkpoint poll where an end-of-track callback exists. On quit the audio worker takes a final decoder snapshot before closing; the existing three-second shutdown deadline preserves the last checkpoint if network I/O blocks. No blocking decoder calls are made on the UI thread for resume.
- App-specific Touch Bar: one contiguous native custom item contains the app icon, a 30-point-high seek surface with 24-point grooved track and 3.5-point vertical thumb, plus equal-width previous/play-pause/next buttons. Taps and drags cover the whole seek range, with one seek on release. The grooves are decorative, not a waveform. The OS may compress the group for available hardware space. The separate macOS Now Playing Control Strip item and its appearance, foreground switching, availability and dismissal remain system-controlled. Public MediaPlayer commands remain registered; no private Touch Bar API.
- Replace horizontal volume slider with a system-accent rotary control: 40 pt normal, 32 pt mini. Up/right drag raises volume, down/left lowers it, scroll wheel and trackpad gestures adjust it, and arrow keys work when focused. The arc shows the 270-degree volume sweep and its pointer uses the same accent. Existing keyboard volume shortcuts and saved volume remain synchronized. The original 11 pt time display shifts left, and the seek track expands into the freed space. Mini and normal content sizes stay 276 × 68 and 358 × 292 pt respectively.
- Move track-count/duration text four points lower in both playlist footers. Preserve the current app icon and bundle identifier.
- Portable tests exercise bookmark validity, geometry, wheel/drag maths and seek endpoints. Native UI, physical Touch Bar operation and BASS runtime resume are not verified in the Linux test environment; build and test on Apple Silicon.

## 0.6.7 Touch Bar, playlist summary, and mini mode

- App Touch Bar: BASSmac icon (show player), wide unlabeled native position slider, then equal-width previous/play-pause/next buttons. Uses the existing asynchronous seek and playback commands. macOS owns Escape and the hardware Control Strip, including brightness and system volume.
- System Now Playing integration: publishes track title, artist, duration, elapsed position, playback rate/state and queue position using MediaPlayer; registers playback, previous/next and arbitrary seek commands. No private Touch Bar APIs, no global event tap, no new polling timer. Actual Now Playing presentation and availability when other apps have focus depend on macOS and the Control Strip settings. Native system appearance need not exactly match the reference screenshot.
- Both playlist footers show total track count and combined duration. The low-priority, one-at-a-time metadata sweep obtains lengths via short-lived BASS decoding channels; tracker length requires prescan. Duplicate playlist entries count separately. The total is updated after adding/removing/reordering; hover to see h:mm:ss and measured/pending/unavailable counts. A partial sum displays ≥; unknown-length streams and unavailable decoders are not counted as zero. WMA lengths may remain unknown until playback via the optional FFmpeg fallback. Some BASS lengths are estimates (notably MP3 without full prescan); the scan does not decode all PCM just to compute a total. Network shares or complex trackers can take time to scan.
- Mini mode is 276 × 68 pt content size (formerly 338 × 75); all transport controls remain. The normal mode's original seek-to-volume width ratio, 232:84, is preserved at every window width, including mini mode. Detached playlist minimum width is 330 pt to leave room for the total. Clock font, existing icon, playback features, bundle identifier and saved preferences are unchanged.

## 0.6.6 app icon

- Uses the selected red B/M monogram on the dark geometric tile. The supplied concept crop was opaque: surrounding sheet margins and partial labels were cropped out, the tile silhouette was given transparent corners, and the original artwork was scaled onto a transparent 1024 px icon canvas. No additional frame, recoloring or redesigned lettering. The `.icns` includes standard sizes from 16 to 1024 px. Tahoe may still apply system icon normalization.
- No changes to playback, preferences or other application behavior.

## 0.6.5 pause indicator

- While paused, the main Play triangle alternates between the native label color (light in Dark Mode, dark in Light Mode) and the system accent every 600 ms. Resuming shows a steady accent-colored Pause icon; stopping restores normal tint. The timer only exists while paused and visible, does not query audio or redraw the playlist, and stops when the window is hidden or the app quits. Reduce Motion uses a steady accent instead.

## 0.6.4 interface simplification

- Restore the original 11 pt regular macOS monospaced time font and time/title dimensions. No Arcade font lookup, font copying, or font registration is needed.
- Both playlist windows use matching rounded native footer buttons: plus/minus on the left, shuffle/repeat on the right. The latter preserve playback mode settings and reflect their active states.
- Left-click the playlist button to show/hide the embedded list (or dock a detached list); right-click or Control-click it to toggle the separate playlist window. Detaching hides the embedded playlist; reattaching restores the previous embedded layout.
- Left-click the gear to open Settings; right-click or Control-click it to toggle Always on Top. Its secondary mode is indicated by the system accent. Separate pin and detach buttons are removed; the same commands remain accessible from the View menu. Shuffle and repeat remain available from the Playback menu when the playlist is hidden.
- Native Touch Bar play/pause and seek support, and the spaced Settings tab strip, are retained from 0.6.3.
- The 0.6.1 selector and file-picker build fixes remain in place.

## Build on Apple Silicon

Install Apple's command-line tools if necessary (`xcode-select --install`), extract this archive and run from its root:

```sh
./build.sh
open "dist/BASSmac.app"
```

The build script obtains the official BASS, Tags, MIDI, FLAC, Opus, WebM and APE SDKs from Un4seen, checks for ARM64 code, builds the application and signs it locally. Internet access is required for the initial SDK downloads. Review Un4seen's licensing terms before distributing the resulting app, especially commercially. See https://www.un4seen.com/.

### Optional decoders

The native MIDI, FLAC, Opus, WebM and APE libraries are included by the build. Enable/disable them under Settings > Add-ons and restart. For MIDI, choose a compatible SoundFont (SF2, SF3, SF2PACK or SFZ, subject to BASSMIDI support); a SoundFont is not bundled. BASSWMA is Windows-only: for unprotected WMA, optionally install a native ARM64 FFmpeg (for example via native Homebrew), or select its executable in Add-ons. WMA is converted to a temporary PCM CAF file before playback, which can add startup delay and disk use. No Windows DLLs or DRM support.

## Interface

- Gear opens Settings directly; secondary click toggles Always on Top. Secondary click on the playlist button detaches or reattaches the playlist.
- Plus/minus and shuffle/repeat buttons below the playlist; delete selected rows or reorder by dragging. Finder drops into the playlist insert at the chosen position; drops on the transport replace the playlist and play the first available track.
- Follows system light/dark appearance and accent colour; independent appearance settings removed.
- Main window mode, position and normal dimensions are restored across launches. The selected display must still be available; otherwise the window is repositioned onscreen.
- Embedded metadata, click-to-position seeking, rounded playlist, uniform numbered columns, accent-highlighted playing row and decorative ten-bar titlebar animation.
- Latest selected red-and-black B/M icon artwork, packaged with transparency.

## Settings

- **Audio:** existing BASS playback buffer, update interval, update threads, device update period, resampling, tracker rendering/interpolation/ramping/pan/amplification and UI refresh settings.
- **Output & Network:** output device, output sample rate, stereo-only mode, asynchronous file reads, read-ahead size, internet stream buffer/prebuffer/timeout, optional bounded remote-file cache and prefetch rate.
- **Effects:** 9-band EQ, preamp, balance, chorus, echo, flanger, distortion and reverb controls. Effects apply to the active channel. Platform/device support and error reporting should be checked on the target Mac.
- **Add-ons:** native codec enablement, SoundFont, MIDI voice limit, optional FFmpeg path.
- **Hotkeys:** configurable local and optional global playback shortcuts.

Restart for changes to engine initialization, output configuration or add-on loading; effects and UI updates are live. The app preserves its existing bundle identifier and preference/playlist storage.

## Network seeking

Playback commands, seek operations and position queries are dispatched to a serial audio worker rather than the AppKit event loop. While a seek is pending, the UI indicates seeking; rapid seek requests are coalesced. The default BASS read-ahead buffer is 8 MiB. For mounted remote volumes, the player attempts to progressively prefetch a prefix of the active file into an automatically cleaned-up temporary disk cache (256 MiB maximum by default, 4 MiB/s prefetch cap). Reads outside the cached prefix still go to the original file. Where the custom file stream is not accepted, the player falls back to regular BASS file opening. This is not a full-file cache for tracks exceeding the cap, and not a guarantee of instant random seeking. Underlying stalled network I/O may still delay audio commands, while the UI should stay responsive. Folder enumeration is not covered by this change.

## Verification

Run `./test.sh` for portable model, source syntax and file cache checks. This release passed 375 portable Swift model checks (including playlist reorder/insertion permutations, footer geometry and one-way magnetic window attachment), portable C cache tests, audio-worker Swift/C interface type checking and syntax checks. The audio-worker Swift/C interface also passed type checking with the local toolchain. Actual BASS SDK linking, AppKit compilation, native playlist window-drag and mouse-release behaviour, pause-indicator rendering and timing, secondary-click handling, native button tinting, hardware Touch Bar operation, MediaPlayer Now Playing registration, playlist duration probing with the real BASS libraries, Tahoe rendering, hardware playback, add-on decoding, window restoration, effect behaviour and SMB latency remain unverified. Test these on Apple Silicon before using this as a stable release. The full BASS SDK is not exposed: recording, sample synthesis, multi-device mixing, 3D positioning, encoding, and other unrelated/unsupported features are outside this release.
