#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
swiftc Sources/MediaFiles.swift Sources/VisualizerPattern.swift Sources/PlayerLayout.swift Sources/PlaybackBehavior.swift Sources/PlaybackResume.swift Sources/AdvancedPreferences.swift Sources/MachO.swift Sources/Preferences.swift Tests/main.swift -o "$TEMP/player-tests"
"$TEMP/player-tests"
swiftc -frontend -parse Sources/*.swift
swiftc -typecheck -swift-version 5 -import-objc-header Sources/AudioBridge.h Sources/AdvancedPreferences.swift Sources/MachO.swift Sources/PlaybackResume.swift Sources/AudioWorker.swift
cc -std=gnu11 -Wall -Wextra -Werror -pthread -I Sources Sources/NetworkCache.c Tests/network_cache.c -o "$TEMP/network-cache-tests"
"$TEMP/network-cache-tests"
bash -n build.sh
echo 'Swift syntax and build script syntax passed.'
if command -v python3 >/dev/null; then
    python3 tools/test_release.py
fi
bash -n release.sh
