#!/bin/bash
# Build a local, arm64-only app. Run on Apple Silicon with Xcode command-line tools.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo "Run on an Apple Silicon Mac in a native arm64 terminal." >&2; exit 1; }
xcrun --find swiftc >/dev/null
xcrun --find clang >/dev/null
WORK="$ROOT/.build"
SDK_DIR="$WORK/bass-sdk"
mkdir -p "$WORK" "$ROOT/dist"
if [[ ! -f "$SDK_DIR/.extracted" ]]; then
    ARCHIVE="${BASS_ARCHIVE:-$WORK/bass24-osx.zip}"
    if [[ ! -f "$ARCHIVE" ]]; then
        echo 'Downloading the official BASS macOS SDK from Un4seen Developments.'
        /usr/bin/curl --fail --location --retry 2 --output "$ARCHIVE.tmp" https://www.un4seen.com/files/bass24-osx.zip
        mv "$ARCHIVE.tmp" "$ARCHIVE"
    fi
    mkdir -p "$SDK_DIR"
    /usr/bin/ditto -x -k "$ARCHIVE" "$SDK_DIR"
    touch "$SDK_DIR/.extracted"
fi
HEADER="$(find "$SDK_DIR" -iname bass.h -type f -print -quit)"
LIB="$(find "$SDK_DIR" -iname libbass.dylib -type f -print -quit)"
[[ -n "$HEADER" && -n "$LIB" ]] || { echo "Missing bass.h or libbass.dylib in SDK." >&2; exit 1; }
TAGS_DIR="$WORK/tags-sdk"
if [[ ! -f "$TAGS_DIR/.extracted" ]]; then
    TAGS_ZIP="${TAGS_ARCHIVE:-$WORK/basstags-osx.zip}"
    if [[ ! -f "$TAGS_ZIP" ]]; then
        echo 'Downloading the native BASS Tags macOS SDK.'
        /usr/bin/curl --fail --location --retry 2 --output "$TAGS_ZIP.tmp" https://www.un4seen.com/files/z/3/basstags-osx.zip
        mv "$TAGS_ZIP.tmp" "$TAGS_ZIP"
    fi
    mkdir -p "$TAGS_DIR"
    /usr/bin/ditto -x -k "$TAGS_ZIP" "$TAGS_DIR"
    touch "$TAGS_DIR/.extracted"
fi
TAGS_HEADER="$(find "$TAGS_DIR" -iname tags.h -type f -print -quit)"
TAGS_LIB="$(find "$TAGS_DIR" -iname libtags.dylib -type f -print -quit)"
[[ -n "$TAGS_HEADER" && -n "$TAGS_LIB" ]] || { echo "Missing tags.h or libtags.dylib in Tags SDK." >&2; exit 1; }
APP="$ROOT/dist/BASSmac.app"
# Replace only this script's generated app bundle.
rm -rf "$APP"
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/MacOS" "$APP/Contents/Resources"
FRAMEWORKS="$APP/Contents/Frameworks"
copy_arm64() {
    local src="$1" dest="$2" archs
    archs="$(xcrun lipo -archs "$src")"
    case " $archs " in *" arm64 "*) ;; *) echo "Not an ARM64 library: $src" >&2; exit 1 ;; esac
    if [[ "$archs" == arm64 ]]; then cp "$src" "$dest"; else xcrun lipo "$src" -thin arm64 -output "$dest"; fi
    chmod u+w "$dest"
    xcrun install_name_tool -id "@rpath/$(basename "$dest")" "$dest"
    /usr/bin/codesign --force --sign - "$dest"
}
copy_arm64 "$LIB" "$FRAMEWORKS/libbass.dylib"
copy_arm64 "$TAGS_LIB" "$FRAMEWORKS/libtags.dylib"
# Older Tags SDK builds may have a loader-relative BASS dependency. Keep the
# same-directory Frameworks layout and normalize any absolute dylib path.
while IFS= read -r dependency; do
    [[ "$(basename "$dependency")" == libbass.dylib ]] || continue
    if [[ "$dependency" != '@rpath/libbass.dylib' ]]; then
        xcrun install_name_tool -change "$dependency" '@rpath/libbass.dylib' "$FRAMEWORKS/libtags.dylib"
    fi
done < <(xcrun otool -L "$FRAMEWORKS/libtags.dylib" | tail -n +2 | awk '{print $1}')
/usr/bin/codesign --force --sign - "$FRAMEWORKS/libtags.dylib"
# Official native playback add-ons. Fail clearly if any required SDK cannot be
# downloaded or lacks an ARM64 slice, rather than silently dropping a format.
MIDI_HEADER=""
for addon in bassmidi bassflac bassopus basswebm bassape; do
    addon_dir="$WORK/$addon-sdk"
    archive="$WORK/${addon}24-osx.zip"
    if [[ ! -f "$addon_dir/.extracted" ]]; then
        if [[ ! -f "$archive" ]]; then
            echo "Downloading official $addon macOS SDK."
            /usr/bin/curl --fail --location --retry 2 --output "$archive.tmp" "https://www.un4seen.com/files/${addon}24-osx.zip"
            mv "$archive.tmp" "$archive"
        fi
        mkdir -p "$addon_dir"
        /usr/bin/ditto -x -k "$archive" "$addon_dir"
        touch "$addon_dir/.extracted"
    fi
    addon_lib="$(find "$addon_dir" -iname "lib$addon.dylib" -type f -print -quit)"
    [[ -n "$addon_lib" ]] || { echo "Missing lib$addon.dylib in official SDK." >&2; exit 1; }
    copy_arm64 "$addon_lib" "$FRAMEWORKS/lib$addon.dylib"
    addon_txt="$(find "$addon_dir" -iname "$addon.txt" -type f -print -quit)"
    if [[ -n "$addon_txt" ]]; then cp "$addon_txt" "$APP/Contents/Resources/$addon.txt"; fi
    if [[ "$addon" == bassmidi ]]; then MIDI_HEADER="$(find "$addon_dir" -iname bassmidi.h -type f -print -quit)"; fi
done
[[ -n "$MIDI_HEADER" ]] || { echo "Missing bassmidi.h in the MIDI SDK." >&2; exit 1; }
# Optional extra *decoder* dylibs supplied by the user. Never replace the
# official libraries or attempt to execute a Windows DLL.
shopt -s nullglob
for file in "$ROOT"/Vendor/Addons/*.dylib; do
    [[ -e "$FRAMEWORKS/$(basename "$file")" ]] && continue
    copy_arm64 "$file" "$FRAMEWORKS/$(basename "$file")"
done
# All shipped dylibs use the same rpath. Normalize linked BASS/add-on names.
for file in "$FRAMEWORKS"/*.dylib; do
    while IFS= read -r dependency; do
        base="$(basename "$dependency")"
        [[ -f "$FRAMEWORKS/$base" && "$base" != "$(basename "$file")" ]] || continue
        if [[ "$dependency" != "@rpath/$base" ]]; then
            xcrun install_name_tool -change "$dependency" "@rpath/$base" "$file"
        fi
    done < <(xcrun otool -L "$file" | tail -n +2 | awk '{print $1}')
    /usr/bin/codesign --force --sign - "$file"
done
# Keep the SDK's license/readme if present.
BASS_TXT="$(find "$SDK_DIR" -iname bass.txt -type f -print -quit)"
if [[ -n "$BASS_TXT" ]]; then cp "$BASS_TXT" "$APP/Contents/Resources/BASS.txt"; fi
TAGS_TXT="$(find "$TAGS_DIR" -iname tags.txt -type f -print -quit)"
if [[ -n "$TAGS_TXT" ]]; then cp "$TAGS_TXT" "$APP/Contents/Resources/TAGS.txt"; fi
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
xcrun clang -arch arm64 -mmacosx-version-min=12.0 -O2 -I "$(dirname "$HEADER")" -I "$(dirname "$TAGS_HEADER")" -I "$(dirname "$MIDI_HEADER")" -c "$ROOT/Sources/AudioBridge.c" -o "$WORK/AudioBridge.o"
xcrun clang -arch arm64 -mmacosx-version-min=12.0 -O2 -std=gnu11 -c "$ROOT/Sources/NetworkCache.c" -o "$WORK/NetworkCache.o"
xcrun clang -arch arm64 -mmacosx-version-min=12.0 -O2 -c "$ROOT/Sources/Hotkeys.c" -o "$WORK/Hotkeys.o"
xcrun swiftc -target arm64-apple-macosx12.0 -swift-version 5 -O -whole-module-optimization \
    -import-objc-header "$ROOT/Sources/AudioBridge.h" \
    "$ROOT/Sources/MachO.swift" "$ROOT/Sources/AdvancedPreferences.swift" "$ROOT/Sources/AudioWorker.swift" "$ROOT/Sources/AdvancedSettings.swift" "$ROOT/Sources/MediaFiles.swift" "$ROOT/Sources/VisualizerPattern.swift" "$ROOT/Sources/TitlebarVisualizer.swift" "$ROOT/Sources/PlayerLayout.swift" "$ROOT/Sources/PlaybackBehavior.swift" "$ROOT/Sources/PlaybackResume.swift" "$ROOT/Sources/RotaryVolume.swift" "$ROOT/Sources/PlaybackTouchBar.swift" "$ROOT/Sources/SystemNowPlaying.swift" "$ROOT/Sources/Appearance.swift" "$ROOT/Sources/Preferences.swift" "$ROOT/Sources/Settings.swift" "$ROOT/Sources/main.swift" "$WORK/AudioBridge.o" "$WORK/NetworkCache.o" "$WORK/Hotkeys.o" \
    -framework AppKit -framework MediaPlayer -framework QuartzCore -framework Carbon -framework UniformTypeIdentifiers -L "$FRAMEWORKS" -lbass -ltags \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -o "$APP/Contents/MacOS/BASSmac"
/usr/bin/codesign --force --sign - "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
echo "Built $APP"
xcrun lipo -archs "$APP/Contents/MacOS/BASSmac"
echo "Open it with: open \"$APP\""
