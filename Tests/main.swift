import Foundation

var count = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError(label) }
    count += 1; print("PASS: \(label)")
}
let suite = "local.nativemoduleplayer.tests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
// v0.6: legacy accent is no longer a user preference. Audio data persists.
defaults.set(0.75, forKey: "volume")
defaults.set(["/example/test.xm"], forKey: "tracks")
check(defaults.double(forKey: "volume") == 0.75 && defaults.stringArray(forKey: "tracks") == ["/example/test.xm"], "Existing playback data remains independent of settings")
let required = ["title", "time", "seek", "volume", "previous", "play", "stop", "next", "playlist", "mini", "settings"]
for (name, layout) in [("normal", PlayerLayout.normal), ("mini", PlayerLayout.mini)] {
    check(required.allSatisfy { layout.controls[$0] != nil }, "\(name) has all player controls")
    check(["shuffle", "repeat", "floating", "separate"].allSatisfy { layout.controls[$0] == nil }, "\(name) has no redundant transport buttons")
    check(layout.controls.values.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.w > 0 && $0.h > 0 && $0.x+$0.w <= layout.width && $0.y+$0.h <= layout.height }, "\(name) geometry stays within bounds")
    let frames = Array(layout.controls.values)
    check(frames.indices.allSatisfy { i in
        ((i+1)..<frames.count).allSatisfy { j in
            let a = frames[i], b = frames[j]
            return a.x+a.w <= b.x || b.x+b.w <= a.x || a.y+a.h <= b.y || b.y+b.h <= a.y
        }
    }, "\(name) controls do not overlap")
}
check(PlayerLayout.normal.width == 358 && PlayerLayout.normal.visibleHeight(playlistExpanded: true) == 292, "Expanded layout 358 × 292")
check(PlayerLayout.normal.visibleHeight(playlistExpanded: false) == 84, "Collapsed height 84")
check(PlayerLayout.normal.controls.filter { $0.key != "playlistBody" }.values.allSatisfy { $0.y+$0.h <= 84 }, "Collapsed controls are not clipped")
check(PlayerLayout.normal.playlistBody!.y >= 84, "Playlist starts below collapsed controls")
check(PlayerLayout.mini.width == 276 && PlayerLayout.mini.visibleHeight(playlistExpanded: false) == 68 && PlayerLayout.mini.playlistBody == nil, "Mini layout 276 × 68")
// v0.4: persistence, input validation, playlist transformations and resize geometry.
let audioDefaults = AudioPreferences()
check(audioDefaults.valid && audioDefaults.refreshHz == 1 && audioDefaults.devicePeriod == 20, "Conservative v0.4 defaults are valid")
check(AudioPreferences.load(defaults) == audioDefaults, "Fresh audio settings load defaults")
var audio = audioDefaults; audio.buffer = 800; audio.updatePeriod = 75; audio.moduleRate = 48000; audio.stopBack = true; audio.save(defaults)
check(AudioPreferences.load(defaults) == audio, "All audio preferences persist")
audio.buffer = 75
check(!audio.valid, "Unsafe buffer/update interval rejected")
audio.save(defaults)
check(AudioPreferences.load(defaults).buffer == 800, "Invalid changes do not overwrite saved settings")
var invalid = audioDefaults; invalid.updateThreads = 0; check(!invalid.valid, "Automatic updates cannot be disabled accidentally")
invalid = audioDefaults; invalid.src = 5; check(!invalid.valid, "Unsupported SRC choice rejected")
invalid = audioDefaults; invalid.refreshHz = 0; check(!invalid.valid, "Invalid refresh frequency rejected")
defaults.set(Data([1,2,3]), forKey: AudioPreferences.key)
check(AudioPreferences.load(defaults) == audioDefaults, "Malformed audio preferences fall back safely")
let initialKeys = ShortcutPreferences()
check(ShortcutPreferences.load(defaults) == initialKeys && !initialKeys.global, "Global shortcuts opt-in; eight local shortcuts")
check(initialKeys.bindings.count == 8 && initialKeys.bindings[.playPause]?.globalEligible == false, "Unmodified Space never registered globally")
var customKeys = initialKeys; customKeys.global = true; customKeys.bindings[.playPause] = PlaybackShortcut(key: 49, modifiers: PlaybackShortcut.control | PlaybackShortcut.option, label: "Space"); customKeys.bindings.removeValue(forKey: .stop); customKeys.save(defaults)
check(ShortcutPreferences.load(defaults) == customKeys, "Global flag, custom combination and disabled action persist")
check(customKeys.bindings[.playPause]!.globalEligible && customKeys.bindings[.playPause]!.display == "⌃⌥Space", "Modified Space can be global and displays modifiers")
check(PlaybackShortcut(key: 49, modifiers: 0, label: "Space").matches(.init(key: 49, modifiers: 0, label: " ")), "Shortcut matching uses hardware code, not display label")
check(Set(initialKeys.bindings.values.map { "\($0.key):\($0.modifiers)" }).count == 8, "Default shortcuts are unique")
let removeFirst = PlaylistEdit.removal(count: 5, rows: IndexSet([0,1]), current: 3)
check(removeFirst.order == [2,3,4] && removeFirst.current == 1, "Removing earlier rows preserves playing track identity")
let removeCurrent = PlaylistEdit.removal(count: 5, rows: IndexSet([0,2]), current: 2)
check(removeCurrent.order == [1,3,4] && removeCurrent.current == nil && removeCurrent.selection == IndexSet(integer: 1), "Removing playing row selects next surviving row")
let removeLast = PlaylistEdit.removal(count: 5, rows: IndexSet([4]), current: 4)
check(removeLast.selection == IndexSet(integer: 3), "Removing last row selects previous survivor")
let removeAll = PlaylistEdit.removal(count: 5, rows: IndexSet(integersIn: 0..<5), current: 3)
check(removeAll.order.isEmpty && removeAll.current == nil && removeAll.selection.isEmpty, "Removing all rows is safe")
let moveDown = PlaylistEdit.move(count: 5, rows: IndexSet([1,2]), before: 5, current: 2)
check(moveDown.order == [0,3,4,1,2] && moveDown.current == 4 && moveDown.selection == IndexSet([3,4]), "Moving contiguous rows down preserves order and playing track")
let moveUp = PlaylistEdit.move(count: 5, rows: IndexSet([2,4]), before: 0, current: 3)
check(moveUp.order == [2,4,0,1,3] && moveUp.current == 4 && moveUp.selection == IndexSet([0,1]), "Moving noncontiguous rows up preserves order")
let noMove = PlaylistEdit.move(count: 5, rows: IndexSet([1,2]), before: 2, current: 3)
check(noMove.order == [0,1,2,3,4] && noMove.current == 3, "Dropping inside selected block is a no-op")
var cases = 0
for n in 1...7 {
    for mask in 1..<(1 << n) {
        let rows = IndexSet((0..<n).filter { mask & (1 << $0) != 0 })
        for target in 0...n {
            for playing in 0..<n {
                let edit = PlaylistEdit.move(count: n, rows: rows, before: target, current: playing)
                precondition(edit.order.sorted() == Array(0..<n))
                precondition(edit.order[edit.current!] == playing)
                precondition(edit.selection.map { edit.order[$0] } == Array(rows))
                precondition(edit.order.filter { !rows.contains($0) } == (0..<n).filter { !rows.contains($0) })
                cases += 1
            }
        }
    }
}
check(cases > 1000, "Exhaustive drag permutations preserve row identity and ordering (\(cases) cases)")
for (w,h) in [(358.0,150.0),(358,292),(500,600),(1200,800),(1920,1080)] {
    let frames = PlayerLayout.normal.controls.keys.map { PlayerLayout.normal.resizedFrame($0, width: w, height: h) }
    check(frames.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.w > 0 && $0.h > 0 && $0.x+$0.w <= w && $0.y+$0.h <= h }, "Resized layout fits \(w) × \(h)")
    check(frames.indices.allSatisfy { i in ((i+1)..<frames.count).allSatisfy { j in let a = frames[i], b = frames[j]; return a.x+a.w <= b.x || b.x+b.w <= a.x || a.y+a.h <= b.y || b.y+b.h <= a.y } }, "Resized layout has no overlaps at \(w) × \(h)")
}
// v0.5 metadata formatting, FLAC comments, seek geometry, and folder insertion.
check(TrackMetadata(artist: "  Orbital ", title: "Halcyon").displayName(fallback: "01.mp3") == "Orbital — Halcyon", "Artist and title take precedence over filename")
check(TrackMetadata(title: "Árvíztűrő tükörfúrógép").displayName(fallback: "x.flac") == "Árvíztűrő tükörfúrógép", "Title-only and Unicode tags are preserved")
check(TrackMetadata(artist: "Artist", title: " ").displayName(fallback: "x.mp3") == "Artist — x.mp3", "Artist-only metadata uses filename for missing title")
check(TrackMetadata().displayName(fallback: "01.mp3") == "01.mp3", "Missing tags fall back to filename")
check(TrackMetadata(title: "line1\nline2").displayName(fallback: "x") == "line1 line2", "Multiline tags stay on one row")
check(seekFraction(x: 55, lower: 5, upper: 105) == 0.5, "Click halfway seeks to 50%")
check(seekFraction(x: 30, lower: 10, upper: 110) == 0.2 && seekFraction(x: 90, lower: 10, upper: 110) == 0.8, "Pointer position maps to proportional playback position")
check(seekFraction(x: -10, lower: 5, upper: 105) == 0 && seekFraction(x: 200, lower: 5, upper: 105) == 1, "Seek clicks clamp to track endpoints")
check(seekFraction(x: .nan, lower: 1, upper: 2) == 0 && seekFraction(x: 1, lower: 2, upper: 2) == 0, "Degenerate seek geometry handled safely")
let ins = PlaylistInsertion(count: 5, before: 2, inserting: 3, current: 3)
check(ins.position == 2 && ins.current == 6 && ins.selection == IndexSet([2,3,4]), "Insertion before current track preserves its identity")
check(PlaylistInsertion(count: 5, before: 4, inserting: 2, current: 1).current == 1, "Insertion after playing row leaves its index unchanged")
check(PlaylistInsertion(count: 5, before: -5, inserting: 2, current: 0).position == 0, "Insertion clamps at start")
check(PlaylistInsertion(count: 5, before: 99, inserting: 2, current: 4).position == 5, "Insertion clamps at end")
check(PlaylistInsertion(count: 0, before: 0, inserting: 2, current: nil).selection == IndexSet([0,1]), "Insertion into empty playlist")
var insertCases = 0
for n in 1...25 { for row in 0...n { for playing in 0..<n { for added in 1...4 {
    let edit = PlaylistInsertion(count: n, before: row, inserting: added, current: playing)
    var ids = Array(0..<n); ids.insert(contentsOf: Array(repeating: -1, count: added), at: edit.position)
    precondition(ids[edit.current!] == playing && edit.selection.allSatisfy { ids[$0] == -1 })
    insertCases += 1
} } } }
check(insertCases > 20000, "Insertion permutations preserve playing identity (\(insertCases) cases)")
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("BASSmac-tests-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: scratch.appendingPathComponent("Sub"), withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: scratch) }
for path in ["10.mp3", "2.MP3", "Sub/01.xm", "cover.jpg", ".hidden.mp3", "Sub/notes.txt"] {
    try Data().write(to: scratch.appendingPathComponent(path))
}
let files = MediaFiles.collect([scratch]); let names = files.map(\.lastPathComponent)
check(names == ["2.MP3", "10.mp3", "01.xm"], "Folder expansion is recursive, numeric-sorted, case-insensitive, and filters non-audio/hidden files")
check(MediaFiles.collect([scratch.appendingPathComponent("cover.jpg")]).isEmpty, "Non-audio-only drop is rejected")
check(MediaFiles.collect([scratch.appendingPathComponent("2.MP3"), scratch.appendingPathComponent("2.MP3")]).count == 2, "Duplicate entries remain allowed")
func little(_ n: Int) -> [UInt8] { (0..<4).map { UInt8((n >> ($0*8)) & 255) } }
var comment = little(0) + little(3)
for value in ["ALBUM=An album", "artist=Björk", "TITLE=Jóga"] { let b = Array(value.utf8); comment += little(b.count) + b }
check(FLACMetadata.comments(comment) == TrackMetadata(artist: "Björk", title: "Jóga"), "FLAC Vorbis comments, mixed case and UTF-8")
check(FLACMetadata.comments([255,255,255,255]).title.isEmpty, "Malformed FLAC vendor length safely rejected")
let fakeFLAC = scratch.appendingPathComponent("synthetic.flac")
var flac = Array("fLaC".utf8) + [0,0,0,34] + Array(repeating: UInt8(0), count: 34)
flac += [0x84, UInt8((comment.count >> 16) & 255), UInt8((comment.count >> 8) & 255), UInt8(comment.count & 255)] + comment
try Data(flac).write(to: fakeFLAC)
check(FLACMetadata.read(fakeFLAC) == TrackMetadata(artist: "Björk", title: "Jóga"), "FLAC file metadata blocks traversed without audio decoding")
check(VisualizerPattern.count == 10 && VisualizerPattern.peaks.count == 10, "Exactly ten decorative title-bar bars")
check(VisualizerPattern.mode(state: 1, visible: true, reduceMotion: false) == .animated, "Animate only during visible playback")
check([0,2,3,4].allSatisfy { VisualizerPattern.mode(state: $0, visible: true, reduceMotion: false) == .flat }, "Stopped, stalled and paused states are flat")
check(VisualizerPattern.mode(state: 1, visible: false, reduceMotion: false) == .flat, "Hidden playback stops animation")
check(VisualizerPattern.mode(state: 1, visible: true, reduceMotion: true) == .still, "Reduce Motion produces static activity indicator")
check((0..<10).allSatisfy { i in let f = VisualizerPattern.frames(i); return f.first == VisualizerPattern.flatScale && f.last == f.first && f.allSatisfy { $0 >= VisualizerPattern.flatScale && $0 <= 1 } }, "Bar scales stay in bounds and loops join without a jump")
check((0..<10).allSatisfy { (2.5...5.0).contains(VisualizerPattern.duration($0)) } && Set((0..<10).map(VisualizerPattern.duration)).count == 10, "Slow, staggered animation periods")
check([0,9,10,99,100,100000].map { PlayerLayout.numberColumnWidth(trackCount: $0) } == [24,24,28,28,36,60], "Right-aligned number column grows for longer playlists")
// New persisted audio / DSP settings, native-only WMA validation and footer geometry.
let ad = AdvancedPreferences()
check(ad.valid && ad.fileReadAheadMB == 8 && ad.networkDiskCacheMB == 256 && ad.asynchronousFiles, "Default read-ahead and bounded disk cache")
check(AdvancedPreferences.load(defaults) == ad, "Fresh advanced preferences")
var ap = ad; ap.networkDiskCacheMB = 1024; ap.fileReadAheadMB = 32; ap.deviceUID = "Test Device UID"; ap.soundFont = "/example/test.sf2"; ap.disabledAddons = ["libbassape.dylib"]; ap.save(defaults)
check(AdvancedPreferences.load(defaults) == ap, "Output UID, file cache, SoundFont and disabled decoder survive restart")
ap.fileReadAheadMB = 0; check(!ap.valid, "Reject invalid buffer size")
ap = ad; ap.internetPrebufferPercent = 101; check(!ap.valid, "Reject invalid prebuffer percentage")
ap = ad; ap.networkCacheRateMB = 100; check(!ap.valid, "Reject invalid prefetch rate")
ap = ad; ap.networkDiskCacheMB = 0; check(ap.valid, "Disk cache can be disabled")
let fx = EffectsPreferences(); check(fx.valid && !fx.eqEnabled && fx.gains.allSatisfy{$0 == 0} && fx.volume(0.5) == 0.5, "DSP bypassed by default; volume unchanged")
var fx2 = fx; fx2.eqEnabled = true; fx2.gains[2] = 4; fx2.preamp = -6; fx2.echo = 20; fx2.save(defaults)
check(EffectsPreferences.load(defaults) == fx2, "Equalizer, preamp and effects persist")
check(abs(Double(fx2.volume(1)) - pow(10,-6.0/20)) < 0.0001, "Preamp dB converted to linear amplitude")
fx2.gains[0] = 16; check(!fx2.valid, "Reject out-of-range EQ gain")
fx2 = fx; fx2.echoFeedback = .nan; check(!fx2.valid, "Reject invalid DSP numbers")
check(MachO.hasARM64([0xcf,0xfa,0xed,0xfe,0x0c,0x00,0x00,0x01]), "ARM64 thin Mach-O accepted")
check(!MachO.hasARM64([0xcf,0xfa,0xed,0xfe,0x07,0x00,0x00,0x01]), "Intel-only executable rejected")
check(MachO.hasARM64([0xca,0xfe,0xba,0xbe,0,0,0,1,1,0,0,12] + Array(repeating:0,count:16)), "Universal Mach-O ARM64 slice accepted")
check(!MachO.hasARM64([0xca,0xfe,0xba,0xbe,0,0,0,100]), "Truncated architecture table rejected")
check(MediaFiles.extensions.isSuperset(of:["mid","flac","opus","wma","webm","ape","mka"]), "All requested file extensions recognized")
for h in [150.0,292,600,1080] {
    let body = PlayerLayout.normal.resizedFrame("playlistBody", width:358, height:h)
    check(body.y + body.h <= h - 34 && body.h > 0, "Playlist has a fixed footer gap at height \(h)")
}
// v0.6.4: original time field geometry; symmetric playlist footer groups.
for l in [PlayerLayout.normal, PlayerLayout.mini] {
    let t = l.controls["time"]!, title = l.controls["title"]!, seek = l.controls["seek"]!
    let originalWidth = l.width == 358 ? 118.0 : 113.0
    let originalHeight = l.width == 358 ? 19.0 : 18.0
    check(t.w == originalWidth && t.h == originalHeight && title.x + title.w <= t.x && t.y + t.h <= seek.y, "Restored original clock and title geometry")
}
for (flipped, sizes) in [(true, [(358.0,150.0), (358,292), (500,500), (1000,800)]), (false, [(330.0,120.0), (390,270), (600,400), (1000,800)])] {
    for (w,h) in sizes {
        let footer = PlayerLayout.playlistFooterFrames(width: w, height: h, flipped: flipped)
        let f = PlayerLayout.footerOrder.map { footer[$0]! }
        check(f.count == 4 && f.allSatisfy { $0.w == 28 && $0.h == 24 && $0.x >= 8 && $0.x + $0.w <= w - 8 && $0.y >= 0 && $0.y + $0.h <= h }, "Four matching footer buttons fit \(w) × \(h), flipped=\(flipped)")
        check(zip(f, f.dropFirst()).allSatisfy { $0.x + $0.w <= $1.x } && f[0].x == 8 && f[3].x + f[3].w == w - 8, "Footer left and right groups remain anchored without overlap")
        check(flipped ? PlayerLayout.normal.resizedFrame("playlistBody", width: w, height: h).y + PlayerLayout.normal.resizedFrame("playlistBody", width: w, height: h).h <= f[0].y : f[0].y + f[0].h <= 34, "Footer stays below the playlist viewport")
    }
}
for compact in [false, true] {
    for expanded in [false, true] {
        check(!PlayerLayout.embeddedPlaylistVisible(compact: compact, expanded: expanded, detached: true), "Detached playlist suppresses embedded playlist (compact=\(compact), expanded=\(expanded))")
        check(PlayerLayout.embeddedPlaylistVisible(compact: compact, expanded: expanded, detached: false) == (!compact && expanded), "Reattachment restores prior layout (compact=\(compact), expanded=\(expanded))")
    }
}
let slots = PlayerLayout.settingsTabFrames
check(slots.count == 5 && slots.allSatisfy { $0.x >= 0 && $0.x + $0.w <= 526 && $0.h == 36 }, "All Settings tabs fit the header")
check(zip(slots, slots.dropFirst()).allSatisfy { $1.x - ($0.x + $0.w) >= 8 }, "Independent Settings tab slots have at least 8 pt gaps")
// v0.6.5: only a visible paused player blinks. Stalling is still playing.
check(PlaybackIndicator.mode(state: 3, visible: true, reduceMotion: false) == .blink, "User pause blinks the Play icon")
check(PlaybackIndicator.mode(state: 4, visible: true, reduceMotion: false) == .blink, "Device pause also indicates paused playback")
check([1, 2].allSatisfy { PlaybackIndicator.mode(state: $0, visible: true, reduceMotion: false) == .accent }, "Playing and buffering retain steady accent")
check([0, 5].allSatisfy { PlaybackIndicator.mode(state: $0, visible: true, reduceMotion: false) == .neutral }, "Stopped or unknown state never blinks")
check([3, 4].allSatisfy { PlaybackIndicator.mode(state: $0, visible: false, reduceMotion: false) == .neutral }, "Hidden paused player needs no animation")
check([3, 4].allSatisfy { PlaybackIndicator.mode(state: $0, visible: true, reduceMotion: true) == .accent }, "Reduce Motion uses a steady pause indicator")
check(PlaybackIndicator.halfPeriod == 0.6, "Turn-signal cadence is 600 ms per color")
// v0.6.8: fixed-size rotary volume, clock shifted left, and extra seek space.
for l in [PlayerLayout.normal, PlayerLayout.mini] {
    for w in [l.width, l.width + 100, l.width + 500] {
        let seek = l.resizedFrame("seek", width: w, height: l.height)
        let knob = l.resizedFrame("volume", width: w, height: l.height)
        let title = l.resizedFrame("title", width: w, height: l.height)
        let time = l.resizedFrame("time", width: w, height: l.height)
        let size = l.width == 358 ? 40.0 : 32.0
        check(knob.w == size && knob.h == size && knob.x + knob.w == w - 8, "Knob retains size and right margin at width \(w)")
        check(seek.x + seek.w + 8 == knob.x && time.x + time.w + 8 == knob.x && title.x + title.w + 2 == time.x, "Seek, clock and title stop before knob at width \(w)")
    }
}
for (w, flip) in [(330.0,false), (358.0,true), (800.0,true)] {
    let footer = PlayerLayout.playlistFooterFrames(width: w, height: 292, flipped: flip)
    let info = footer["summary"]!, remove = footer["remove"]!, shuffle = footer["shuffle"]!
    check(info.w >= 188 && remove.x + remove.w < info.x && info.x + info.w < shuffle.x, "Summary has its own footer space at width \(w)")
    check(flip ? info.y == remove.y + 7 : info.y == remove.y - 1, "Summary moved down four points in either coordinate system")
}
var total = PlaylistDurationSummary()
let a = URL(fileURLWithPath: "/a.mp3"), b = URL(fileURLWithPath: "/b.flac"), c = URL(fileURLWithPath: "/c.xm"), radio = URL(string: "https://example.com/radio")!
check(total.text == "0 tracks · 0m", "Empty playlist summary")
total.replaceTracks([a,b,a,c,radio])
check(total.count == 5 && total.pending == 4 && total.unknown == 1 && total.text == "5 tracks · …", "Unscanned files pending; internet radio unknown")
total.record(1850, for: a)
check(total.known == 2 && total.pending == 2 && total.seconds == 3700 && total.text == "5 tracks · ≥1h 1m…", "Duplicates counted twice; partial total flagged")
total.record(100, for: b); total.record(-1, for: c)
check(total.known == 3 && total.pending == 0 && total.unknown == 2 && total.seconds == 3800 && total.text == "5 tracks · ≥1h 3m", "Unavailable lengths not treated as zero")
total.record(110, for: b)
check(total.seconds == 3810 && total.known == 3, "Replacing a measurement adjusts rather than doubles total")
total.record(.nan, for: c)
check(total.unknown == 2 && total.pending == 0, "Nonfinite measurements are unavailable")
total.replaceTracks([b,a,a])
check(total.seconds == 3810 && total.text == "3 tracks · 1h 3m" && total.pending == 0, "Removing entries and reordering retains valid lengths")
total.replaceTracks([b])
check(total.text == "1 track · 1m 50s" && total.detail.contains("0:01:50"), "Exact seconds are available in tooltip")
total.record(140, for: a)
check(total.seconds == 110 && total.count == 1, "Late results for removed entries ignored")
total.replaceTracks([radio]); total.record(200, for: radio)
check(total.pending == 0 && total.unknown == 0 && total.seconds == 200, "Known finite stream length can be learned during playback")
total.replaceTracks([])
check(total.count == 0 && total.seconds == 0 && total.measurements.isEmpty, "Clear resets measurements and counts")
// Bookmarks survive application exit and playlist reordering, with duplicate
// occurrences tied to the saved row. Missing or corrupt entries fail closed.
let resume = PlaybackResume(row: 2, url: a, position: 87.5, duration: 300)
PlaybackResume.save(resume, to: defaults)
check(PlaybackResume.load(defaults, tracks: [a,b,a,c]) == resume, "Resume preserves duplicate occurrence and fractional position")
check(PlaybackResume.load(defaults, tracks: [c,b,a]) == resume, "Correct URL at saved row is restored")
let moved = PlaybackResume.load(defaults, tracks: [a,b,c])
check(moved?.row == 0 && moved?.position == 87.5, "Unique moved track can be recovered")
check(PlaybackResume.load(defaults, tracks: [a,a,b]) == nil, "Ambiguous duplicate after external playlist change is not guessed")
check(PlaybackResume.load(defaults, tracks: [b,c]) == nil, "Removed track is not resumed")
check(PlaybackResume(row: 0, url: a, position: 300, duration: 300).position == 0, "Finished track resumes from beginning")
check(PlaybackResume(row: 0, url: a, position: .nan, duration: 300).position == 0, "Nonfinite seek checkpoint discarded")
check(PlaybackResume(row: 0, url: a, position: 10, duration: -1).position == 0, "Unknown duration cannot restore byte seek")
check(PlaybackResume(row: 0, url: radio, position: 10, duration: 300).position == 0, "Live streams reconnect without seeking")
check(PlaybackResume.offset(90, duration: 60) == 0, "Changed shorter file does not seek past end")
PlaybackResume.save(nil, to: defaults)
check(PlaybackResume.load(defaults, tracks: [a,b]) == nil, "Clearing playlist clears resume data")
defaults.set(Data([0xff,0]), forKey: PlaybackResume.key)
check(PlaybackResume.load(defaults, tracks: [a,b]) == nil, "Corrupt bookmark ignored")
check(ControlPosition.dragVolume(initial: 0.5, dx: 0, dy: 80) == 1, "Upward drag raises volume")
check(ControlPosition.dragVolume(initial: 0.5, dx: -80, dy: 0) == 0, "Leftward drag lowers volume")
check(ControlPosition.wheelVolume(initial: 0.5, delta: 1, precise: false) > 0.5, "Wheel raises volume")
check(ControlPosition.wheelVolume(initial: 0.02, delta: -10, precise: true) == 0, "Trackpad scroll clamps at zero")
check(ControlPosition.knobAngle(0) == 225 && ControlPosition.knobAngle(1) == -45 && ControlPosition.knobAngle(0.5) == 90, "270-degree rotary sweep")
for width in [80.0,240,480,750] {
    check(ControlPosition.scrubberFraction(-1, width: width) == 0 && ControlPosition.scrubberFraction(width, width: width) == 1, "Touch scrubber reaches endpoints at width \(width)")
    for f in [0.0,0.1,0.5,0.9,1.0] {
        check(abs(ControlPosition.scrubberFraction(ControlPosition.scrubberX(f, width: width), width: width) - f) < 0.00001, "Marker corresponds to seek position at width \(width), fraction \(f)")
    }
}
// v0.6.9: durations, finite queue cycles, seek projection and display geometry.
check(MediaFiles.extensions.contains("fst"), "FST accepted by importer")
var previousAudio = AudioPreferences(); previousAudio.stopBack = false; previousAudio.save(defaults)
check(AudioPreferences.load(defaults).stopBack, "Existing settings migrate to single-pass module playback")
var lengths = PlaylistDurationSummary(); lengths.replaceTracks([a,b,c,radio])
check(lengths.rowDuration(for: a) == "…" && lengths.rowDuration(for: radio) == "—", "Pending and unknown row lengths distinguished")
lengths.record(3671.9, for: a); lengths.record(245.9, for: b); lengths.record(-1, for: c)
check(lengths.rowDuration(for: a) == "1:01:11" && lengths.rowDuration(for: b) == "4:05" && lengths.rowDuration(for: c) == "—", "Duration column supports hours and missing data")
var cycle = PlaybackCycle()
check(cycle.candidates(count: 4, current: 1, shuffle: false, repeatPlaylist: false) == [2,3], "Normal playback advances in row order")
check(cycle.candidates(count: 4, current: 3, shuffle: false, repeatPlaylist: false).isEmpty, "Non-repeating queue ends at final row")
check(cycle.candidates(count: 4, current: 3, shuffle: false, repeatPlaylist: true) == [0,1,2,3], "Explicit repeat restarts queue")
for n in [1,2,8,100] {
    cycle.reset(); cycle.mark(0); var row = 0
    for _ in 1..<n {
        let next = cycle.candidates(count: n, current: row, shuffle: true, repeatPlaylist: false)
        check(!next.isEmpty && Set(next).isDisjoint(with: cycle.visited), "Shuffle excludes visited rows for queue size \(n)")
        row = next[0]; cycle.mark(row)
    }
    check(cycle.visited.count == n && cycle.candidates(count: n, current: row, shuffle: true, repeatPlaylist: false).isEmpty, "Shuffle exhausts all \(n) rows")
    check(!cycle.candidates(count: n, current: row, shuffle: true, repeatPlaylist: true).isEmpty, "Repeat can start a fresh shuffled cycle")
}
check(SeekProjection.fraction(position: 25, duration: 100, age: 0.5, maxAge: 1.25, playing: true) == 0.255, "Seek interpolates between samples")
check(SeekProjection.fraction(position: 25, duration: 100, age: 10, maxAge: 1.25, playing: true) == 0.2625, "Stale snapshots do not extrapolate indefinitely")
check(SeekProjection.fraction(position: 25, duration: 100, age: 10, maxAge: 1.25, playing: false) == 0.25, "Paused seek position does not move")
check(SeekProjection.fraction(position: 99.9, duration: 100, age: 1, maxAge: 1.25, playing: true) == 1, "Seek projection clamps at end")
let mainFrame = CGRect(x: -600, y: 120, width: 358, height: 110)
let playlistSize = CGSize(width: 350, height: 290)
let edges: [(PlaylistAttachment.Edge, CGRect)] = [
    (.left, CGRect(x: mainFrame.minX-350-8, y: mainFrame.maxY-290, width: 350, height: 290)),
    (.right, CGRect(x: mainFrame.maxX+8, y: mainFrame.maxY-290, width: 350, height: 290)),
    (.top, CGRect(x: mainFrame.minX+5, y: mainFrame.maxY+8, width: 350, height: 290)),
    (.bottom, CGRect(x: mainFrame.minX+5, y: mainFrame.minY-290-8, width: 350, height: 290))
]
for (edge, nearby) in edges {
    let attachment = PlaylistAttachment.nearby(main: mainFrame, playlist: nearby)
    check(attachment?.edge == edge, "Snap to \(edge.rawValue) edge")
    let snapped = attachment!.playlistFrame(main: mainFrame, size: playlistSize)
    let moved = mainFrame.offsetBy(dx: 120, dy: -45)
    check(PlaylistAttachment.followingFrame(main: moved, playlist: snapped, attachment: attachment) == snapped.offsetBy(dx: 120, dy: -45), "Attached playlist follows player translation for \(edge.rawValue)")
    check(PlaylistAttachment.followingFrame(main: moved, playlist: snapped, attachment: nil) == snapped, "Independent playlist stays put when main moves for \(edge.rawValue)")
    check(PlaylistAttachment.afterPlaylistMove(main: mainFrame, playlist: nearby) == attachment, "Playlist release attaches on \(edge.rawValue)")
    check(PlaylistAttachment.afterPlaylistMove(main: mainFrame, playlist: nearby, allowSnap: false) == nil, "Option-drag suppresses attachment on \(edge.rawValue)")
    let far = CGRect(x: 800, y: 800, width: 350, height: 290)
    let released = PlaylistAttachment.afterPlaylistMove(main: mainFrame, playlist: far)
    check(released == nil, "Dragging playlist away releases \(edge.rawValue) attachment")
    check(PlaylistAttachment.followingFrame(main: moved, playlist: far, attachment: released) == far, "Released playlist remains independent for \(edge.rawValue)")
    let persisted = try! JSONDecoder().decode(PlaylistAttachment.self, from: JSONEncoder().encode(attachment!))
    check(persisted == attachment, "Existing saved attachment is compatible for \(edge.rawValue)")
}
check(PlaylistAttachment.nearby(main: mainFrame, playlist: CGRect(x: 800, y: 800, width: 350, height: 290)) == nil, "Faraway windows remain independent")
// A playlist can be slid along the attached edge, then follow with its new offset.
let originalRight = edges.first { $0.0 == .right }!.1
let slidRight = originalRight.offsetBy(dx: 0, dy: -48)
let newRight = PlaylistAttachment.afterPlaylistMove(main: mainFrame, playlist: slidRight)!
check(newRight.edge == .right && newRight.offset == -48, "Moving only the playlist changes its attachment offset")
check(newRight.playlistFrame(main: mainFrame, size: playlistSize).maxY == slidRight.maxY, "Snap preserves the new offset along the edge")
check(PlaylistAttachment.followingFrame(main: mainFrame.offsetBy(dx: 8, dy: 0), playlist: originalRight, attachment: nil) == originalRight, "Main movement cannot magnetically acquire an independent playlist")
let leftDisplay = CGRect(x: -1920, y: 0, width: 1920, height: 1080), rightDisplay = CGRect(x: 0, y: 0, width: 1440, height: 900)
let placement = WindowPlacement(frame: mainFrame, display: 11, screen: leftDisplay)
let data = try! JSONEncoder().encode(placement)
let restored = try! JSONDecoder().decode(WindowPlacement.self, from: data)
check(restored.restoredFrame(size: mainFrame.size, matchingScreen: leftDisplay, visibleScreens: [leftDisplay,rightDisplay]) == mainFrame, "Negative coordinate secondary display survives save and restore")
let movedDisplay = leftDisplay.offsetBy(dx: 100, dy: 80)
check(restored.restoredFrame(size: mainFrame.size, matchingScreen: movedDisplay, visibleScreens: [movedDisplay,rightDisplay]) == mainFrame.offsetBy(dx: 100, dy: 80), "Relative position restored on rearranged display")
let missing = restored.restoredFrame(size: mainFrame.size, matchingScreen: nil, visibleScreens: [rightDisplay])!
check(WindowPlacement.visible(missing, screens: [rightDisplay]), "Disconnected monitor falls back to usable placement")
print("\(count) total checks passed.")
