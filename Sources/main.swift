import AppKit
import QuartzCore

private func canReadFileURLs(_ info: NSDraggingInfo) -> Bool {
    info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
}
private func draggedFileURLs(_ info: NSDraggingInfo) -> [URL] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
    weak var owner: PlayerController?
    override var mouseDownCanMoveWindow: Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { canReadFileURLs(sender) ? .copy : [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        owner?.dropOnPlayer(sender) ?? false
    }
}

// A scroll view can receive external drops in the area below the table's last
// row. Route them to insertion, never to the parent's replacement action.
final class PlaylistScrollView: NSScrollView {
    weak var owner: PlayerController?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { canReadFileURLs(sender) ? .copy : [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let list = documentView as? NSTableView else { return false }
        return owner?.dropOnPlaylist(sender, table: list) ?? false
    }
}

// Retain AppKit's drawing, tint, focus and keyboard accessibility. Replace
// only pointer handling, so the system's click-to-step preference cannot
// override the requested click-to-position behavior.
final class TrackingSlider: NSSlider {
    private(set) var tracking = false
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private func position(for event: NSEvent) -> Double {
        let x = convert(event.locationInWindow, from: nil).x
        let bar = (cell as? NSSliderCell)?.barRect(flipped: isFlipped) ?? .zero
        let usable = bar.width > 0 ? bar : bounds
        let fraction = seekFraction(x: Double(x), lower: Double(usable.minX), upper: Double(usable.maxX))
        return userInterfaceLayoutDirection == .rightToLeft ? 1 - fraction : fraction
    }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        tracking = true
        defer { tracking = false }
        if acceptsFirstResponder { window?.makeFirstResponder(self) }
        doubleValue = position(for: event)
        // Preview the knob locally and submit exactly one seek on release.
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            doubleValue = position(for: next)
            if next.type == .leftMouseUp { break }
            displayIfNeeded()
        }
        sendAction(action, to: target)
    }
}

final class PlaylistTable: NSTableView {
    var dense = true
    var onDelete: ((IndexSet) -> Void)?
    func fitTitleColumn(to width: CGFloat) {
        guard tableColumns.count == 3 else { return }
        let title = tableColumns[1]
        let available = max(title.minWidth, width - tableColumns[0].width - tableColumns[2].width - 3 * intercellSpacing.width)
        if abs(title.width - available) > 0.5 { title.width = available }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 {
            if !selectedRowIndexes.isEmpty { onDelete?(selectedRowIndexes) }; return
        }
        super.keyDown(with: event)
    }
}

// Secondary mouse actions are separate from the primary NSButton action.
// Control-click is included for trackpads and single-button mice. A context
// menu is not presented; the alternate command runs exactly once.
final class SecondaryActionButton: NSButton {
    var onSecondaryAction: (() -> Void)?
    override func rightMouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onSecondaryAction?()
    }
    override func rightMouseUp(with event: NSEvent) {}
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), onSecondaryAction != nil {
            if isEnabled { onSecondaryAction?() }
            return
        }
        super.mouseDown(with: event)
    }
}

private struct PlaylistModeButtons {
    let shuffle: NSButton
    let repeatPlaylist: NSButton
    let summary: NSTextField
}

final class PlayerController: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private var playerWindow: NSWindow!
    private var visualizer: TitlebarVisualizer?
    private var highlightedIndex: Int?
    private var playbackTouchBars: [PlaybackTouchBar] = []
    private var systemNowPlaying: SystemNowPlaying?
    private var lastMediaSeek = false
    private var playlistDetached = UserDefaults.standard.bool(forKey: "separatePlaylistVisible")
    private var playlistWindow: NSWindow!
    private var table: NSTableView!
    private var embeddedTable: NSTableView?
    private var playlistExpanded = UserDefaults.standard.object(forKey: "playlistExpanded") == nil || UserDefaults.standard.bool(forKey: "playlistExpanded")
    private var embeddedModeButtons: PlaylistModeButtons?
    private var detachedModeButtons: PlaylistModeButtons?
    private var repeatMenuItem: NSMenuItem?
    private var shuffleMenuItem: NSMenuItem?
    private var floatingMenuItem: NSMenuItem?
    private var separateMenuItem: NSMenuItem?
    private var settingsButton: NSButton?
    private var playlistButton: NSButton?
    private var advancedPreferences = AdvancedPreferences.load(.standard)
    private var effectsPreferences = EffectsPreferences.load(.standard)
    private var activeAdvanced = AdvancedPreferences.load(.standard)
    private let audioWorker = AudioWorker()
    private var audioState = AudioSnapshot() {
        didSet { snapshotTime = ProcessInfo.processInfo.systemUptime }
    }
    private var snapshotTime = ProcessInfo.processInfo.systemUptime
    private var seekAnimationTimer: Timer?
    private var playbackCycle = PlaybackCycle()
    private var attachment: PlaylistAttachment? = {
        guard let data = UserDefaults.standard.data(forKey: "playlistAttachmentV069") else { return nil }
        return try? JSONDecoder().decode(PlaylistAttachment.self, from: data)
    }()
    private var arrangingWindows = false
    private var playlistMoveTimer: Timer?
    private var playlistMoveSuppressesSnap = false
    private var closingMainWindow = false
    private var opening = false
    private var pollInFlight = false
    private var seeking = false
    private var pendingSeek: Double?
    private var addonStatus: [String: String] = [:]
    private var outputDevices: [OutputDevice] = []
    private var terminatingAudio = false
    private var terminationReplied = false
    private let timeFont: NSFont = .monospacedSystemFont(ofSize: 11, weight: .regular)
    private var settingsPanel: SettingsPanel?
    private var audioPreferences = AudioPreferences.load(.standard)
    private var shortcuts = ShortcutPreferences.load(.standard)
    private var keyMonitor: Any?
    private var globalRegistered = Set<PlaybackAction>()
    private var globalStatus = ""
    private var settingsFocused = false
    private var generation: UInt32 = 0
    private var playlistRevision: UInt64 = 0
    private let rowDragType = NSPasteboard.PasteboardType("local.nativemoduleplayer.playlist-row")
    private var rebuilding = false
    private var normalWidth = max(358, min(10000, UserDefaults.standard.double(forKey: "normalWidth") > 0 ? UserDefaults.standard.double(forKey: "normalWidth") : 358))
    private var normalHeight = max(150, min(10000, UserDefaults.standard.double(forKey: "normalHeight") > 0 ? UserDefaults.standard.double(forKey: "normalHeight") : 292))
    private var volumeKnob: RotaryVolume!
    private var compact = UserDefaults.standard.bool(forKey: "mini")
    private var floating = UserDefaults.standard.bool(forKey: "floating")
    private var repeatPlaylist = UserDefaults.standard.bool(forKey: "repeat")
    private var shuffle = UserDefaults.standard.bool(forKey: "shuffle")
    private var volume: Double = UserDefaults.standard.object(forKey: "volume") == nil ? 0.8 : min(1, max(0, UserDefaults.standard.double(forKey: "volume")))
    private var tracks: [URL] = []
    // A single serial utility worker probes metadata and lengths. Visible rows
    // and the current track take priority over the incremental duration sweep.
    private var playlistSummary = PlaylistDurationSummary()
    private var summaryRevision: UInt64?
    private var durationScan: [URL] = []
    private var durationScanIndex = 0
    private var durationProbe: URL?
    private let metadataQueue: OperationQueue = {
        let queue = OperationQueue(); queue.name = "BASSmac.metadata"; queue.maxConcurrentOperationCount = 1; queue.qualityOfService = .utility; return queue
    }()
    private var metadataCache: [URL: TrackMetadata] = [:]
    private var metadataPending: [URL: Operation] = [:]
    private var metadataEpoch: UInt64 = 0
    private var metadataDevice: UInt32 = 0
    private var terminating = false
    private var index: Int? = nil
    private var loaded = false
    private var checkpointPosition = 0.0
    private var checkpointDuration = -1.0
    private var lastResumeSave = -Double.infinity
    private var timer: Timer?
    private var titleLabel: NSTextField!
    private var timeLabel: NSTextField!
    private var playButton: NSButton!
    private var playIcon: NSImage?
    private var pauseIcon: NSImage?
    private var previousPlaying: Bool?
    private var playTintMode: PlaybackIndicator.Mode?
    private var pauseBlinkTimer: Timer?
    private var pauseBlinkAccent = true
    private var seekSlider: TrackingSlider!
    private var base: FlippedView!
    private var ready = false
    private var launched = false
    private var pendingFiles: [URL] = []
    private var duration = -1.0
    private var statusText = "No track selected"
    private let prefs = UserDefaults.standard
    private var layout: PlayerLayout { compact ? .mini : .normal }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ignore obsolete skin preferences; preserve all playback and playlist settings.
        prefs.removeObject(forKey: "skinPath")
        prefs.removeObject(forKey: "bundledSkinName")
        prefs.removeObject(forKey: "accentPreference")
        NSApp.appearance = nil
        makeMenus()
        makePlaylistWindow()
        playerWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 352, height: 120), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        playerWindow.title = "BASSmac"
        playerWindow.isReleasedWhenClosed = false
        playerWindow.isMovableByWindowBackground = true
        playerWindow.level = floating ? .floating : .normal
        playerWindow.delegate = self
        installPlaybackTouchBar(on: playerWindow)
        installPlaybackTouchBar(on: playlistWindow)
        let indicator = TitlebarVisualizer(frame: NSRect(x: 0, y: 0, width: 55, height: 20))
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = indicator; accessory.layoutAttribute = .right
        playerWindow.addTitlebarAccessoryViewController(accessory)
        visualizer = indicator
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayAccessibilityChanged(_:)), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        let a = audioPreferences
        let basicConfigured = np_config(Int32(a.buffer), Int32(a.updatePeriod), Int32(a.updateThreads), Int32(a.devicePeriod), Int32(a.src), Int32(a.moduleRate), Int32(a.interpolation), Int32(a.ramping), Int32(a.amplification), Int32(a.separation), a.stopBack)
        let advanced = activeAdvanced
        let extraConfigured = np_config_extra(advanced.asynchronousFiles, Int32(advanced.fileReadAheadMB), Int32(advanced.internetBufferMS), Int32(advanced.internetPrebufferPercent), Int32(advanced.internetTimeoutMS))
        let configured = basicConfigured && extraConfigured
        if !configured { NSLog("One or more BASS configuration options were rejected; check audio diagnostics.") }
        np_set_end_callback { token in controller.trackEnded(token) }
        ready = advanced.deviceUID.withCString { np_init_device($0, Int32(advanced.outputRate), advanced.stereo) }
        if ready { metadataDevice = np_metadata_device(); audioWorker.device = metadataDevice }
        _ = np_hotkeys_init { id in if let action = PlaybackAction(rawValue: Int(id)) { controller.performShortcut(action) } }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in guard let self = self else { return event }; return self.handleKey(event) }
        registerGlobalShortcuts()
        if ready, let frameworks = Bundle.main.privateFrameworksURL,
           let items = try? FileManager.default.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil) {
            for item in items.sorted(by: { $0.path < $1.path }) where item.pathExtension == "dylib" && !(["libbass.dylib", "libtags.dylib"].contains(item.lastPathComponent)) {
                if advanced.disabledAddons.contains(item.lastPathComponent) { addonStatus[item.lastPathComponent] = "Disabled"; continue }
                let handle = item.path.withCString { np_plugin($0) }
                addonStatus[item.lastPathComponent] = handle == 0 ? "Error \(np_error())" : "Loaded"
                if handle == 0 { NSLog("BASS add-on could not load: %@ (%d)", item.lastPathComponent, np_error()) }
            }
        }
        if ready, addonStatus["libbassmidi.dylib"] == "Loaded" {
            if !advanced.soundFont.withCString({ np_midi_config($0, Int32(advanced.midiVoices)) }) { NSLog("BASSMIDI rejected its SoundFont or voice settings."); addonStatus["libbassmidi.dylib"] = "Loaded; MIDI configuration failed" }
        }
        outputDevices = OutputDevice.available()
        systemNowPlaying = SystemNowPlaying { [weak self] action in self?.handleMediaAction(action) ?? false }
        if let saved = prefs.stringArray(forKey: "tracks") { tracks = saved.map { raw in
            if let url = URL(string: raw), ["http", "https", "ftp"].contains(url.scheme?.lowercased() ?? "") { return url }
            return URL(fileURLWithPath: raw)
        } }
        if let saved = PlaybackResume.load(prefs, tracks: tracks) {
            index = saved.row; checkpointPosition = saved.position; checkpointDuration = saved.duration
            statusText = displayName(tracks[saved.row])
            requestMetadata(tracks[saved.row], priority: true)
        }
        reloadPlaylists()
        rebuildPlayer()
        playerWindow.center()
        restorePlacement(playerWindow, key: "playerPlacementV069", legacy: "playerTopLeft", restoreSize: false)
        playlistWindow.center()
        restorePlacement(playlistWindow, key: "playlistPlacementV069", legacy: nil, restoreSize: true)
        if playlistDetached {
            alignAttachedPlaylist()
            playlistWindow.orderFront(nil)
        }
        playerWindow.makeKeyAndOrderFront(nil)
        // Ordering a window can make AppKit relocate it to the active Space.
        // Reapply once after ordering, before enabling persistence callbacks.
        restorePlacement(playerWindow, key: "playerPlacementV069", legacy: "playerTopLeft", restoreSize: false)
        if playlistDetached {
            if attachment == nil { restorePlacement(playlistWindow, key: "playlistPlacementV069", legacy: nil, restoreSize: true) }
            alignAttachedPlaylist()
        }
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.addObserver(self, selector: #selector(systemColorsChanged(_:)), name: NSColor.systemColorsDidChangeNotification, object: nil)
        launched = true; saveWindowState(); syncRefreshTimer()
        if playlistDetached { updateWindowButtons() }
        if let row = index, tracks.indices.contains(row) { table.scrollRowToVisible(row); embeddedTable?.scrollRowToVisible(row) }
        if !pendingFiles.isEmpty { let files = pendingFiles; pendingFiles.removeAll(); add(files) }
        if !ready { alert("Audio initialization failed", "BASS error \(np_error()). Check the default audio output and the bundled library.") }
        else if !configured { alert("Audio settings", "BASS rejected one or more settings. Check Settings → Audio; supported settings were applied.") }
    }
    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        visualizer?.setMode(.flat)
        systemNowPlaying?.shutdown()
        timer?.invalidate(); seekAnimationTimer?.invalidate(); pauseBlinkTimer?.invalidate(); pauseBlinkTimer = nil; cancelPlaylistMove(); saveWindowState()
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }; np_hotkeys_shutdown(); np_set_end_callback(nil)
        persistPlaylist()
        terminating = true; metadataQueue.cancelAllOperations()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminatingAudio { return .terminateLater }
        terminatingAudio = true; terminating = true; timer?.invalidate(); seekAnimationTimer?.invalidate(); pauseBlinkTimer?.invalidate(); pauseBlinkTimer = nil; cancelPlaylistMove(); saveWindowState(); persistPlaylist()
        let checkpointToken: UInt32? = loaded ? generation : nil
        metadataQueue.cancelAllOperations(); generation &+= 1; systemNowPlaying?.shutdown()
        let finish: () -> Void = { [weak self] in
            guard let self = self, !self.terminationReplied else { return }
            self.terminationReplied = true; sender.reply(toApplicationShouldTerminate: true)
        }
        audioWorker.shutdown(token: generation, checkpointToken: checkpointToken, metadata: metadataQueue, checkpoint: { [weak self] snapshot in
            guard let self = self, !self.terminationReplied else { return }
            self.updateCheckpoint(snapshot, force: true)
        }, completion: finish)
        // A disconnected SMB mount may block a kernel read for many seconds.
        // Do not make quitting depend indefinitely on that I/O completing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: finish)
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        playerWindow?.makeKeyAndOrderFront(nil); return true
    }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let files = filenames.map { URL(fileURLWithPath: $0) }
        if launched { add(files) } else { pendingFiles.append(contentsOf: files) }
        sender.reply(toOpenOrPrint: .success)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Capture the real position before AppKit closes or moves the window.
        saveWindowState()
        if sender === playerWindow { closingMainWindow = true }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        if let w = notification.object as? NSWindow {
            if w === playerWindow { closingMainWindow = true; NSApp.terminate(nil) }
            else if w === playlistWindow && !terminating { setPlaylistDetached(false, closing: true) }
        }
    }
    private var expandedNormal: Bool { PlayerLayout.embeddedPlaylistVisible(compact: compact, expanded: playlistExpanded, detached: playlistDetached) }
    private func saveNormalDimensions() {
        guard expandedNormal, !rebuilding, let size = playerWindow?.contentView?.bounds.size else { return }
        normalWidth = Double(size.width); normalHeight = Double(size.height)
        prefs.set(normalWidth, forKey: "normalWidth"); prefs.set(normalHeight, forKey: "normalHeight")
    }
    private func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    private func savePlacement(_ window: NSWindow, key: String) {
        guard window.isVisible, !window.isMiniaturized,
              WindowPlacement.visible(window.frame, screens: NSScreen.screens.map(\.visibleFrame)) else { return }
        let screen = window.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(window.frame) })
        let placement = WindowPlacement(frame: window.frame, display: screen.flatMap { displayID($0) }, screen: screen?.frame)
        if let data = try? JSONEncoder().encode(placement) { prefs.set(data, forKey: key) }
        if window === playerWindow { prefs.set(NSStringFromPoint(placement.topLeft), forKey: "playerTopLeft") }
    }
    private func restorePlacement(_ window: NSWindow, key: String, legacy: String?, restoreSize: Bool) {
        let screens = NSScreen.screens
        if let data = prefs.data(forKey: key), let placement = try? JSONDecoder().decode(WindowPlacement.self, from: data) {
            let matching = screens.first { placement.display != nil && displayID($0) == placement.display }
            let size = restoreSize ? NSSize(width: max(window.minSize.width, min(placement.size.width, 10000)), height: max(window.minSize.height, min(placement.size.height, 10000))) : window.frame.size
            if let frame = placement.restoredFrame(size: size, matchingScreen: matching?.frame, visibleScreens: screens.map(\.visibleFrame)) {
                window.setFrame(frame, display: true); return
            }
        }
        if let key = legacy, let value = prefs.string(forKey: key) {
            let top = NSPointFromString(value)
            let frame = NSRect(x: top.x, y: top.y-window.frame.height, width: window.frame.width, height: window.frame.height)
            if WindowPlacement.visible(frame, screens: screens.map(\.visibleFrame)) { window.setFrame(frame, display: true) }
        }
    }
    private func saveWindowState() {
        guard launched, !rebuilding, !arrangingWindows, !closingMainWindow, let w = playerWindow else { return }
        if w.isVisible && !w.isMiniaturized { saveNormalDimensions() }
        prefs.set(compact, forKey: "mini"); prefs.set(playlistExpanded, forKey: "playlistExpanded"); prefs.set(playlistDetached, forKey: "separatePlaylistVisible")
        savePlacement(w, key: "playerPlacementV069")
        if playlistDetached { savePlacement(playlistWindow, key: "playlistPlacementV069") }
        if let a = attachment, let data = try? JSONEncoder().encode(a) { prefs.set(data, forKey: "playlistAttachmentV069") }
        else { prefs.removeObject(forKey: "playlistAttachmentV069") }
    }
    private func alignAttachedPlaylist() {
        guard playlistDetached, let a = attachment, let main = playerWindow, let list = playlistWindow, !arrangingWindows else { return }
        let frame = PlaylistAttachment.followingFrame(main: main.frame, playlist: list.frame, attachment: a)
        guard frame != list.frame else { return }
        // Never restore a snapped window onto a disconnected monitor.
        guard WindowPlacement.visible(frame, screens: NSScreen.screens.map(\.visibleFrame)) else { attachment = nil; return }
        arrangingWindows = true; defer { arrangingWindows = false }
        list.setFrame(frame, display: true)
    }
    private func cancelPlaylistMove() {
        playlistMoveTimer?.invalidate(); playlistMoveTimer = nil
        playlistMoveSuppressesSnap = false
    }
    private func finishPlaylistMove() {
        let allowSnap = !playlistMoveSuppressesSnap && !NSEvent.modifierFlags.contains(.option)
        cancelPlaylistMove()
        guard playlistDetached, !terminating, !closingMainWindow, playerWindow.isVisible, playlistWindow.isVisible else { return }
        attachment = PlaylistAttachment.afterPlaylistMove(main: playerWindow.frame, playlist: playlistWindow.frame, allowSnap: allowSnap)
        alignAttachedPlaylist(); saveWindowState()
    }
    private func beginPlaylistMove() {
        // Clear the link immediately so the playlist can be dragged freely.
        // Only its final location determines a new attachment. A short-lived
        // timer checks mouse release even if AppKit's title-bar tracking loop
        // consumes the mouse-up event. No polling occurs outside a drag.
        attachment = nil
        playlistMoveSuppressesSnap = NSEvent.modifierFlags.contains(.option)
        guard playlistMoveTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self = self, NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self.finishPlaylistMove()
        }
        playlistMoveTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }
    func windowDidMove(_ notification: Notification) {
        guard launched, !rebuilding, !arrangingWindows, !terminating, !closingMainWindow,
              let w = notification.object as? NSWindow, w === playerWindow || w === playlistWindow else { return }
        if playlistDetached, playerWindow.isVisible, playlistWindow.isVisible {
            if w === playerWindow {
                // The player is the only window that may lead an attachment.
                // Do not automatically pick up a nearby independent playlist.
                alignAttachedPlaylist()
            } else {
                // Ignore delayed notifications from our own follower movement.
                let expected = PlaylistAttachment.followingFrame(main: playerWindow.frame, playlist: playlistWindow.frame, attachment: attachment)
                if attachment != nil && abs(expected.minX - playlistWindow.frame.minX) < 0.5 && abs(expected.minY - playlistWindow.frame.minY) < 0.5 { return }
                if NSEvent.pressedMouseButtons & 1 != 0 {
                    beginPlaylistMove()
                    return
                }
                // Also handle a final move notification delivered after mouse-up.
                finishPlaylistMove()
                return
            }
        }
        saveWindowState()
    }
    func windowDidResize(_ notification: Notification) {
        guard !rebuilding, !arrangingWindows else { return }
        if notification.object as? NSWindow === playlistWindow { alignAttachedPlaylist(); return }
        guard notification.object as? NSWindow === playerWindow,
              let size = playerWindow?.contentView?.bounds.size, seekSlider != nil else { return }
        // Extend the seek and title fields while keeping the clock and knob
        // anchored at the right edge.
        for (key, view) in [("title", titleLabel as NSView?), ("time", timeLabel as NSView?), ("seek", seekSlider as NSView?), ("volume", volumeKnob as NSView?)] {
            let f = layout.resizedFrame(key, width: Double(size.width), height: Double(size.height))
            view?.frame = NSRect(x: f.x, y: f.y, width: f.w, height: f.h)
        }
        alignAttachedPlaylist()
    }
    func windowDidEndLiveResize(_ notification: Notification) { alignAttachedPlaylist(); saveWindowState() }
    func windowDidChangeOcclusionState(_ notification: Notification) { if notification.object as? NSWindow === playerWindow { syncRefreshTimer() } }
    func windowDidMiniaturize(_ notification: Notification) { syncRefreshTimer() }
    func windowDidDeminiaturize(_ notification: Notification) { syncRefreshTimer(); refresh() }
    func windowDidBecomeKey(_ notification: Notification) { syncRefreshTimer(); if !rebuilding { refresh() } }
    func windowDidResignKey(_ notification: Notification) { syncRefreshTimer() }
    func applicationDidBecomeActive(_ notification: Notification) { syncRefreshTimer(); if !rebuilding { refresh() } }
    func applicationDidResignActive(_ notification: Notification) { syncRefreshTimer() }
    func applicationDidHide(_ notification: Notification) { syncRefreshTimer() }
    func applicationDidUnhide(_ notification: Notification) { syncRefreshTimer(); refresh() }
    private func makeMenus() {
        let bar = NSMenu(); NSApp.mainMenu = bar
        func submenu(_ name: String) -> NSMenu {
            let item = NSMenuItem(); bar.addItem(item); let menu = NSMenu(title: name); item.submenu = menu; return menu
        }
        func item(_ menu: NSMenu, _ name: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let entry = NSMenuItem(title: name, action: action, keyEquivalent: key); entry.target = self; menu.addItem(entry); return entry
        }
        let app = submenu("BASSmac")
        let about = NSMenuItem(title: "About BASSmac", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""); app.addItem(about)
        app.addItem(.separator()); _ = item(app,"Settings…",#selector(showAudio),","); app.addItem(.separator()); app.addItem(withTitle: "Hide BASSmac", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"); app.addItem(.separator()); app.addItem(withTitle: "Quit BASSmac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("File"); _ = item(file,"Open / Add Files…",#selector(openFiles),"o"); _ = item(file,"Open Stream URL…",#selector(openStream),"u"); _ = item(file,"Remove Selected Tracks",#selector(removeSelected)); _ = item(file,"Clear Playlist",#selector(clearPlaylist),"k")
        let playback = submenu("Playback"); _ = item(playback,"Play / Pause",#selector(togglePlay)); _ = item(playback,"Stop",#selector(stop)); _ = item(playback,"Previous",#selector(previous)); _ = item(playback,"Next",#selector(next)); _ = item(playback,"Playback Hotkeys…",#selector(showHotkeys))
        let repeatItem = item(playback,"Repeat Playlist",#selector(toggleRepeat(_:))); repeatItem.state = repeatPlaylist ? .on : .off; repeatMenuItem = repeatItem
        let shuffleItem = item(playback,"Shuffle",#selector(toggleShuffle(_:))); shuffleItem.state = shuffle ? .on : .off; shuffleMenuItem = shuffleItem
        let view = submenu("View"); _ = item(view,"Playlist",#selector(togglePlaylist),"l"); let separate = item(view,"Separate Playlist Window",#selector(toggleSeparatePlaylist)); separate.state = playlistDetached ? .on : .off; separateMenuItem = separate; _ = item(view,"Mini Mode",#selector(toggleMini),"m"); let top = item(view,"Always on Top",#selector(toggleFloating(_:)),"t"); top.state = floating ? .on : .off; floatingMenuItem = top
    }
    @objc private func showAudio() { showSettings("Audio") }
    @objc private func showHotkeys() { showSettings("Hotkeys") }
    private func showSettings(_ tab: String) {
        if settingsPanel == nil {
            settingsPanel = SettingsPanel(audioPreferences: audioPreferences, advancedPreferences: advancedPreferences, effectsPreferences: effectsPreferences, addonStatus: addonStatus, outputs: outputDevices, shortcuts: shortcuts,
                onAdvanced: { [weak self] value in guard let self = self else { return }; self.advancedPreferences = value; value.save(self.prefs) },
                onEffects: { [weak self] value in guard let self = self else { return }; self.effectsPreferences = value; value.save(self.prefs); if self.loaded || self.opening { self.audioWorker.setEffects(value, volume: self.volume, token: self.generation) { ok in if !ok { self.alert("Audio effects", "One or more effects were unavailable on the active stream.") } } } },
                measure: { [weak self] done in self?.audioWorker.diagnostics(completion: done) },
                onAudio: { [weak self] value in guard let self = self else { return }; self.audioPreferences = value; value.save(self.prefs); self.timer?.invalidate(); self.timer = nil; self.syncRefreshTimer() },
                onShortcuts: { [weak self] value in guard let self = self else { return }; self.shortcuts = value; value.save(self.prefs) },
                onFocus: { [weak self] focused in guard let self = self else { return }; self.settingsFocused = focused; if focused { np_hotkeys_clear(); self.globalRegistered.removeAll() } else { self.registerGlobalShortcuts() } })
        }
        settingsPanel?.hotkeys.report(globalStatus)
        settingsPanel?.show(tab)
    }
    @objc private func systemColorsChanged(_ notification: Notification) { applyAccent() }
    private func registerGlobalShortcuts() {
        np_hotkeys_clear(); globalRegistered.removeAll()
        guard shortcuts.global, !settingsFocused else { globalStatus = "Global shortcuts disabled."; settingsPanel?.hotkeys.report(globalStatus); return }
        var failed: [String] = []
        for action in PlaybackAction.allCases {
            guard let binding = shortcuts.bindings[action], binding.globalEligible else { continue }
            let result = np_hotkey_register(UInt32(action.rawValue), binding.key, binding.modifiers)
            if result == 0 { globalRegistered.insert(action) } else { failed.append("\(action.title) (\(result))") }
        }
        globalStatus = failed.isEmpty ? "\(globalRegistered.count) global shortcuts registered." : "Unavailable (local only): " + failed.joined(separator: ", ")
        settingsPanel?.hotkeys.report(globalStatus)
        if !failed.isEmpty { NSLog("Global hotkeys: %@", globalStatus) }
    }
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        if settingsPanel?.capture(event) == true { return nil }
        guard !settingsFocused, let window = NSApp.keyWindow, window === playerWindow || window === playlistWindow, !(window.firstResponder is NSTextView) else { return event }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "a", let list = activePlaylist {
            window.makeFirstResponder(list); list.selectAll(nil); return nil
        }
        let key = PlaybackShortcut(event: event)
        guard let action = PlaybackAction.allCases.first(where: { shortcuts.bindings[$0]?.matches(key) == true }) else { return event }
        if globalRegistered.contains(action) { return nil } // Carbon handles the registered key.
        if event.isARepeat && [.playPause, .stop, .previous, .next].contains(action) { return nil }
        performShortcut(action); return nil
    }
    func performShortcut(_ action: PlaybackAction) {
        switch action {
        case .playPause: togglePlay()
        case .stop: stop()
        case .previous: previous()
        case .next: next()
        case .volumeUp, .volumeDown:
            let step = action == .volumeUp ? 0.05 : -0.05
            volume = min(1, max(0, volume + step)); volumeKnob?.updateValue(volume); prefs.set(volume, forKey: "volume"); if !seeking && !opening { audioWorker.setVolume(effectsPreferences.volume(volume), token: generation) }
        case .seekBack, .seekForward:
            if loaded && duration > 0 { requestSeek(audioState.position + (action == .seekBack ? -5 : 5)) }
        }
    }
    private func applyAccent() {
        visualizer?.updateColors()
        timeLabel?.textColor = NSColor.controlAccentColor
        seekSlider?.trackFillColor = nil
        volumeKnob?.needsDisplay = true
        updateModeControls(); updateWindowButtons()
        syncPlayTint(force: true)
        for list in [table as NSTableView?, embeddedTable].compactMap({ $0 }) {
            list.enumerateAvailableRowViews { row, _ in
                row.needsDisplay = true
            }
        }
    }
    private func symbol(_ name: String, _ description: String) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: description) else { return nil }
        return image.withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) ?? image
    }
    private func rebuildPlayer(animateDrawer: Bool = false) {
        rebuilding = true; defer { rebuilding = false; alignAttachedPlaylist(); syncRefreshTimer() }
        let width = compact ? layout.width : normalWidth
        let height = expandedNormal ? normalHeight : layout.visibleHeight(playlistExpanded: false)
        let topLeft = NSPoint(x: playerWindow.frame.minX, y: playerWindow.frame.maxY)
        let oldSize = playerWindow.contentView?.bounds.size ?? .zero
        let drawer = animateDrawer && launched && playerVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && abs(oldSize.width - width) < 1 && abs(oldSize.height - height) > 1
        let openingDrawer = drawer && height > oldSize.height
        func targetFrame() -> NSRect {
            let size = playerWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: height)).size
            return NSRect(x: topLeft.x, y: topLeft.y-size.height, width: size.width, height: size.height)
        }
        if drawer && !openingDrawer {
            // Keep the existing rows and footer fixed while the window rolls up.
            base.wantsLayer = true; base.layer?.masksToBounds = true
            for child in base.subviews { child.autoresizingMask.remove([.height, .minYMargin]) }
            playerWindow.contentMinSize = NSSize(width: 1, height: 1)
            playerWindow.setFrame(targetFrame(), display: true, animate: true)
        }
        embeddedTable = nil; embeddedModeButtons = nil; settingsButton = nil; playlistButton = nil; previousPlaying = nil
        pauseBlinkTimer?.invalidate(); pauseBlinkTimer = nil; playTintMode = nil
        playerWindow.appearance = nil
        playerWindow.backgroundColor = .windowBackgroundColor
        playerWindow.contentMinSize = NSSize(width: 1, height: 1)
        playerWindow.contentMaxSize = NSSize(width: 10000, height: 10000)
        if expandedNormal { playerWindow.styleMask.insert(.resizable) } else { playerWindow.styleMask.remove(.resizable) }
        if !openingDrawer { playerWindow.setContentSize(NSSize(width: width, height: height)) }
        base = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height)); base.owner = self; base.autoresizingMask = [.width, .height]
        base.registerForDraggedTypes([.fileURL])
        func rect(_ key: String) -> NSRect {
            let f = layout.resizedFrame(key, width: width, height: height)
            return NSRect(x: f.x, y: f.y, width: f.w, height: f.h)
        }
        func fit(_ view: NSView, _ key: String) {
            if key == "playlistBody" { view.autoresizingMask = [.width, .height] }
            else if PlayerLayout.rightAnchored.contains(key) { view.autoresizingMask = [.minXMargin, .maxYMargin] }
            else if PlayerLayout.stretchesHorizontally.contains(key) { view.autoresizingMask = [.width, .maxYMargin] }
            else { view.autoresizingMask = [.maxXMargin, .maxYMargin] }
        }
        func label(_ key: String) -> NSTextField {
            let view = NSTextField(labelWithString: ""); view.frame = rect(key)
            view.font = key == "title" ? .systemFont(ofSize: 11, weight: .medium) : timeFont
            view.textColor = key == "time" ? NSColor.controlAccentColor : .labelColor; view.lineBreakMode = .byTruncatingTail; view.cell?.truncatesLastVisibleLine = true; fit(view, key); base.addSubview(view); return view
        }
        let symbols: [String: String] = ["previous":"backward.end.fill", "play":"play.fill", "stop":"stop.fill", "next":"forward.end.fill", "playlist":"list.bullet", "mini":compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", "settings":"gearshape"]
        func button(_ key: String, _ title: String, _ tip: String, _ action: Selector, secondary: (() -> Void)? = nil) -> NSButton {
            let view: NSButton
            if let secondary = secondary {
                let alternate = SecondaryActionButton(frame: rect(key))
                alternate.onSecondaryAction = secondary
                alternate.title = title; alternate.target = self; alternate.action = action
                alternate.setButtonType(.momentaryPushIn)
                view = alternate
            } else {
                view = NSButton(title: title, target: self, action: action)
            }
            view.frame = rect(key); view.bezelStyle = .rounded; view.controlSize = .small; view.font = .systemFont(ofSize: 10); view.toolTip = tip; view.setAccessibilityLabel(tip)
            if key == "play" { view.isBordered = false }
            if let image = symbols[key].flatMap({ symbol($0, tip) }) { image.isTemplate = true; view.image = image; view.imagePosition = .imageOnly; view.imageScaling = .scaleProportionallyDown }
            fit(view, key); base.addSubview(view); return view
        }
        titleLabel = label("title"); timeLabel = label("time"); timeLabel.alignment = .right; timeLabel.cell?.usesSingleLineMode = true
        playIcon = symbol("play.fill", "Play")
        pauseIcon = symbol("pause.fill", "Pause")
        playIcon?.isTemplate = true; pauseIcon?.isTemplate = true
        previousPlaying = nil
        _ = button("previous","|◀","Previous track",#selector(previous)); playButton = button("play","▶","Play / pause",#selector(togglePlay)); _ = button("stop","■","Stop",#selector(stop)); _ = button("next","▶|","Next track",#selector(next))
        playlistButton = button("playlist", "≡", "Show / hide playlist", #selector(togglePlaylist), secondary: { [weak self] in self?.toggleSeparatePlaylist() })
        _ = button("mini", compact ? "+" : "−", "Switch player size", #selector(toggleMini))
        settingsButton = button("settings", "⚙", "Settings", #selector(showAudio), secondary: { [weak self] in
            guard let self = self else { return }; self.toggleFloating(self)
        })
        seekSlider = TrackingSlider(frame: rect("seek")); seekSlider.minValue = 0; seekSlider.maxValue = 1; seekSlider.target = self; seekSlider.action = #selector(seek(_:)); seekSlider.frame = rect("seek"); seekSlider.controlSize = .small; seekSlider.isContinuous = false; seekSlider.setAccessibilityLabel("Seek"); fit(seekSlider, "seek"); base.addSubview(seekSlider)
        let vol = RotaryVolume(frame: rect("volume")); vol.minValue = 0; vol.maxValue = 1
        vol.target = self; vol.action = #selector(changeVolume(_:)); vol.isContinuous = true
        vol.setAccessibilityLabel("Volume"); vol.updateValue(volume); fit(vol, "volume"); base.addSubview(vol); volumeKnob = vol
        if expandedNormal, layout.playlistBody != nil {
            let (scroll, list) = makePlaylistView(frame: rect("playlistBody"), dense: true)
            fit(scroll, "playlistBody"); base.addSubview(scroll); embeddedModeButtons = addPlaylistFooter(to: base, flipped: true); embeddedTable = list; list.reloadData()
            if let row = index, tracks.indices.contains(row) { list.scrollRowToVisible(row) }
        }
        if openingDrawer {
            // Populate transport and titles before revealing the new drawer.
            updatePlaylistSummaryLabels(); applyAccent(); refresh()
            base.wantsLayer = true; base.layer?.masksToBounds = true
            let masks = base.subviews.map { ($0, $0.autoresizingMask) }
            for (child, _) in masks { child.autoresizingMask.remove([.height, .minYMargin]) }
            playerWindow.contentView = base
            base.frame.size = oldSize
            playerWindow.setFrame(targetFrame(), display: true, animate: true)
            for (child, mask) in masks { child.autoresizingMask = mask }
        } else { playerWindow.contentView = base; playerWindow.setFrameTopLeftPoint(topLeft) }
        playerWindow.contentMinSize = expandedNormal ? NSSize(width: 358, height: 150) : NSSize(width: width, height: height)
        playerWindow.contentMaxSize = expandedNormal ? NSSize(width: 10000, height: 10000) : NSSize(width: width, height: height)
        updatePlaylistSummaryLabels(); applyAccent(); updateWindowButtons(); refresh()
    }
    private func addPlaylistFooter(to container: NSView, flipped: Bool) -> PlaylistModeButtons {
        let frames = PlayerLayout.playlistFooterFrames(width: Double(container.bounds.width), height: Double(container.bounds.height), flipped: flipped)
        func make(_ key: String, _ title: String, _ iconName: String, _ tip: String, _ action: Selector, toggle: Bool = false) -> NSButton {
            let f = frames[key]!
            let button = NSButton(title: title, target: self, action: action)
            button.frame = NSRect(x: f.x, y: f.y, width: f.w, height: f.h)
            let horizontal: NSView.AutoresizingMask = toggle ? .minXMargin : .maxXMargin
            let vertical: NSView.AutoresizingMask = flipped ? .minYMargin : .maxYMargin
            button.autoresizingMask = [horizontal, vertical]
            button.bezelStyle = .rounded; button.controlSize = .small; button.toolTip = tip; button.setAccessibilityLabel(tip)
            if toggle { button.setButtonType(.pushOnPushOff) }
            if let icon = symbol(iconName, tip) { icon.isTemplate = true; button.image = icon; button.imagePosition = .imageOnly; button.imageScaling = .scaleProportionallyDown }
            container.addSubview(button)
            return button
        }
        _ = make("add", "+", "plus", "Add tracks", #selector(openFiles))
        _ = make("remove", "−", "minus", "Remove selected tracks", #selector(removeSelected))
        let shuffle = make("shuffle", "S", "shuffle", "Shuffle", #selector(toggleShuffle(_:)), toggle: true)
        let repeatPlaylist = make("repeat", "R", "repeat", "Repeat playlist", #selector(toggleRepeat(_:)), toggle: true)
        let f = frames["summary"]!
        let summary = NSTextField(labelWithString: playlistSummary.text)
        summary.frame = NSRect(x: f.x, y: f.y, width: f.w, height: f.h)
        summary.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        summary.textColor = .secondaryLabelColor; summary.alignment = .center
        summary.lineBreakMode = .byTruncatingTail; summary.cell?.usesSingleLineMode = true
        summary.autoresizingMask = [.width, flipped ? .minYMargin : .maxYMargin]
        summary.toolTip = playlistSummary.detail
        container.addSubview(summary)
        return PlaylistModeButtons(shuffle: shuffle, repeatPlaylist: repeatPlaylist, summary: summary)
    }
    private func makePlaylistView(frame: NSRect, dense: Bool) -> (NSScrollView, NSTableView) {
        let scroll = PlaylistScrollView(frame: frame); scroll.owner = self; scroll.registerForDraggedTypes([.fileURL])
        scroll.autoresizingMask = [.width, .height]; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = false
        // Legacy style reserves a stable, narrow scroller gutter; overlay scrollers fade by design.
        scroll.scrollerStyle = .legacy; scroll.verticalScroller?.controlSize = .small
        // Clip the table, row highlights and scroller to one native rounded
        // surface. No bitmap border or hard-coded light/dark palette.
        scroll.borderType = .noBorder; scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8; scroll.layer?.masksToBounds = true
        let list = PlaylistTable(); list.onDelete = { [weak self] rows in self?.remove(rows) }
        list.dense = dense
        list.registerForDraggedTypes([rowDragType, .fileURL]); list.setDraggingSourceOperationMask(.move, forLocal: true); list.setDraggingSourceOperationMask([], forLocal: false)
        let number = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("number"))
        number.title = "#"; number.minWidth = 24; number.maxWidth = 160
        number.width = CGFloat(PlayerLayout.numberColumnWidth(trackCount: tracks.count)); number.resizingMask = []
        list.addTableColumn(number)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("track")); column.title = "Track"; column.minWidth = 50; column.width = max(50, frame.width - number.width - 84); column.resizingMask = .autoresizingMask; list.addTableColumn(column)
        let length = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("duration")); length.title = "Length"; length.minWidth = 66; length.maxWidth = 66; length.width = 66; length.resizingMask = []; list.addTableColumn(length)
        list.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle; list.allowsColumnReordering = false; list.allowsColumnResizing = false
        list.headerView = nil; list.rowHeight = dense ? 18 : 22; list.intercellSpacing = NSSize(width: 2, height: 1); list.usesAlternatingRowBackgroundColors = true; list.style = .plain; list.delegate = self; list.dataSource = self; list.target = self; list.doubleAction = #selector(chooseTrack(_:)); list.allowsMultipleSelection = true; list.autoresizingMask = [.width]; list.frame = NSRect(origin: .zero, size: scroll.contentSize); scroll.documentView = list; list.fitTitleColumn(to: scroll.contentSize.width); return (scroll, list)
    }
    private func makePlaylistWindow() {
        playlistWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 270), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        playlistWindow.title = "Playlist"; playlistWindow.isReleasedWhenClosed = false; playlistWindow.delegate = self; playlistWindow.contentMinSize = NSSize(width: 330, height: 120)
        let container = NSView(frame: playlistWindow.contentView!.bounds)
        let (scroll, list) = makePlaylistView(frame: NSRect(x: 8, y: 34, width: container.bounds.width - 16, height: container.bounds.height - 42), dense: false)
        table = list; container.addSubview(scroll); detachedModeButtons = addPlaylistFooter(to: container, flipped: false); playlistWindow.contentView = container; updateModeControls()
    }
    private func reloadPlaylists(selection: IndexSet? = nil) {
        if summaryRevision != playlistRevision {
            summaryRevision = playlistRevision
            playbackCycle.reset(current: loaded || opening ? index : nil)
            playlistSummary.replaceTracks(tracks)
            var seen = Set<URL>()
            durationScan = tracks.filter { $0.isFileURL && seen.insert($0).inserted }
            durationScanIndex = 0
            updatePlaylistSummaryLabels()
        }
        for list in [table as NSTableView?, embeddedTable].compactMap({ $0 }) {
            let width = CGFloat(PlayerLayout.numberColumnWidth(trackCount: tracks.count))
            if list.tableColumns.first?.width != width {
                list.tableColumns.first?.width = width
                if let viewport = list.enclosingScrollView?.contentSize.width { (list as? PlaylistTable)?.fitTitleColumn(to: viewport) }
            }
            list.reloadData(); if let selection = selection { list.selectRowIndexes(selection, byExtendingSelection: false) }
            list.enumerateAvailableRowViews { view, row in
                (view as? AccentRowView)?.current = self.loaded && self.index == row
            }
        }
        scheduleDurationProbe()
        if titleLabel != nil { refresh() }
    }
    private func updatePlaylistSummaryLabels() {
        let text = playlistSummary.text, detail = playlistSummary.detail
        for buttons in [embeddedModeButtons, detachedModeButtons].compactMap({ $0 }) {
            if buttons.summary.stringValue != text { buttons.summary.stringValue = text }
            if buttons.summary.toolTip != detail { buttons.summary.toolTip = detail }
        }
    }
    private func scheduleDurationProbe() {
        guard ready, !terminating, durationProbe == nil else { return }
        while durationScanIndex < durationScan.count {
            let url = durationScan[durationScanIndex]; durationScanIndex += 1
            guard playlistSummary.measurements[url] == nil, metadataPending[url] == nil else { continue }
            // One low-priority probe at a time avoids queueing an entire NAS
            // library. Existing on-screen and playing-track requests come first.
            durationProbe = url
            requestMetadata(url, background: true)
            return
        }
    }
    private var activePlaylist: NSTableView? {
        NSApp.keyWindow === playlistWindow ? table : (embeddedTable ?? (playlistWindow.isVisible ? table : nil))
    }
    @objc private func removeSelected() {
        if let list = activePlaylist { remove(list.selectedRowIndexes) }
    }
    private func remove(_ rows: IndexSet) {
        guard !rows.isEmpty, !tracks.isEmpty else { return }
        let edit = PlaylistEdit.removal(count: tracks.count, rows: rows, current: index)
        if let old = index, rows.contains(old) { stop(); index = nil; statusText = "No track selected" }
        tracks = edit.order.map { tracks[$0] }; index = edit.current ?? (index == nil ? edit.selection.first : nil)
        if !loaded && !opening { statusText = index.flatMap { tracks.indices.contains($0) ? displayName(tracks[$0]) : nil } ?? "No track selected" }
        playlistRevision &+= 1; persistPlaylist(); reloadPlaylists(selection: edit.selection); refresh()
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard tracks.indices.contains(row) else { return nil }
        let item = NSPasteboardItem(); item.setString("\(playlistRevision):\(row)", forType: rowDragType); return item
    }
    private func draggedRows(_ info: NSDraggingInfo) -> IndexSet? {
        guard let source = info.draggingSource as? NSTableView, source === table || source === embeddedTable,
              let items = info.draggingPasteboard.pasteboardItems, !items.isEmpty else { return nil }
        var rows = IndexSet()
        for item in items {
            guard let text = item.string(forType: rowDragType) else { return nil }
            let parts = text.split(separator: ":")
            guard parts.count == 2, UInt64(parts[0]) == playlistRevision, let row = Int(parts[1]), tracks.indices.contains(row) else { return nil }
            rows.insert(row)
        }
        return rows.isEmpty ? nil : rows
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if draggedRows(info) != nil { tableView.setDropRow(max(0, min(row, tracks.count)), dropOperation: .above); return .move }
        if canReadFileURLs(info) {
            tableView.setDropRow(insertionRow(in: tableView, at: info.draggingLocation), dropOperation: .above); return .copy
        }
        return []
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        if let rows = draggedRows(info) {
            let edit = PlaylistEdit.move(count: tracks.count, rows: rows, before: row, current: index)
            tracks = edit.order.map { tracks[$0] }; index = edit.current; playlistRevision &+= 1
            persistPlaylist(); reloadPlaylists(selection: edit.selection); return true
        }
        let urls = draggedFileURLs(info)
        guard !urls.isEmpty else { return false }
        return insertFiles(MediaFiles.collect(urls), before: row, playIfIdle: false)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = AccentRowView(); view.current = loaded && index == row; return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let isNumber = tableColumn?.identifier.rawValue == "number"
        let isDuration = tableColumn?.identifier.rawValue == "duration"
        let identifier = NSUserInterfaceItemIdentifier(isNumber ? "NumberCell" : isDuration ? "DurationCell" : "TrackCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView) ?? NSTableCellView()
        if cell.textField == nil {
            let label = NSTextField(labelWithString: ""); label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(label); cell.textField = label; cell.identifier = identifier
            NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4), label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        }
        let size: CGFloat = (tableView as? PlaylistTable)?.dense == true ? 11 : 12
        cell.textField?.alignment = isNumber || isDuration ? .right : .left
        cell.textField?.font = isNumber || isDuration ? .monospacedDigitSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        cell.textField?.textColor = isDuration ? .secondaryLabelColor : .labelColor
        cell.textField?.stringValue = isNumber ? "\(row + 1)." : isDuration ? playlistSummary.rowDuration(for: tracks[row]) : displayName(tracks[row])
        cell.textField?.toolTip = isNumber || isDuration ? nil : displayName(tracks[row])
        if !isNumber { requestMetadata(tracks[row]) }
        return cell
    }
    @objc private func chooseTrack(_ sender: NSTableView) { let row = sender.clickedRow; if row >= 0 { start(row) } }
    @objc private func openFiles() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = true; panel.canChooseFiles = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
    @objc private func openStream() {
        let alert = NSAlert(); alert.messageText = "Open audio stream"; alert.informativeText = "Enter a direct HTTP, HTTPS or FTP audio stream URL."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 350, height: 24)); field.placeholderString = "https://…"
        alert.accessoryView = field; alert.addButton(withTitle: "Open"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let url = URL(string: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https", "ftp"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { self.alert("Invalid stream URL", "Use a valid HTTP, HTTPS or FTP address."); return }
        let row = tracks.count; if insertFiles([url], before: row, playIfIdle: false) { start(row) }
    }
    private func displayName(_ url: URL) -> String {
        let fallback = url.isFileURL ? url.lastPathComponent : (url.host ?? url.absoluteString)
        return metadataCache[url]?.displayName(fallback: fallback) ?? fallback
    }
    private func requestMetadata(_ url: URL, priority: Bool = false, background: Bool = false) {
        guard ready, !terminating, url.isFileURL, metadataCache[url] == nil || playlistSummary.measurements[url] == nil else { return }
        if let pending = metadataPending[url] {
            if priority { pending.queuePriority = .veryHigh }
            else if !background { pending.queuePriority = .normal }
            return
        }
        let epoch = metadataEpoch, device = metadataDevice
        let work = BlockOperation { [weak self] in
            let result: (TrackMetadata, Double) = autoreleasepool {
                var length = -1.0
                var artist = [CChar](repeating: 0, count: 8192), title = [CChar](repeating: 0, count: 8192)
                _ = url.path.withCString { path in
                    artist.withUnsafeMutableBufferPointer { a in
                        title.withUnsafeMutableBufferPointer { t in
                            np_read_metadata(path, device, a.baseAddress, a.count, t.baseAddress, t.count, &length)
                        }
                    }
                }
                var tags = TrackMetadata(artist: String(cString: artist), title: String(cString: title))
                if url.pathExtension.lowercased() == "flac", tags.artist.isEmpty || tags.title.isEmpty {
                    let fallback = FLACMetadata.read(url)
                    if tags.artist.isEmpty { tags.artist = fallback.artist }
                    if tags.title.isEmpty { tags.title = fallback.title }
                }
                return (tags, length)
            }
            DispatchQueue.main.async { [weak self] in self?.metadataFinished(url, result: result.0, length: result.1, epoch: epoch) }
        }
        work.queuePriority = priority ? .veryHigh : (background ? .low : .normal)
        metadataPending[url] = work; metadataQueue.addOperation(work)
    }
    private func metadataFinished(_ url: URL, result: TrackMetadata, length: Double, epoch: UInt64) {
        guard !terminating, epoch == metadataEpoch else { return }
        metadataPending.removeValue(forKey: url)
        // A successful playback measurement (including converted WMA) wins
        // over a later failed background probe.
        if playlistSummary.measurements[url].map({ $0 >= 0 }) != true {
            playlistSummary.record(length, for: url)
        }
        if durationProbe == url { durationProbe = nil }
        updatePlaylistSummaryLabels()
        updateDurationCells(url)
        defer { scheduleDurationProbe() }
        let previousName = displayName(url); metadataCache[url] = result
        let name = displayName(url)
        guard previousName != name else { return }
        // Touch instantiated cells only. Future off-screen cells use the cache.
        for list in [table as NSTableView?, embeddedTable].compactMap({ $0 }) {
            list.enumerateAvailableRowViews { _, row in
                guard self.tracks.indices.contains(row), self.tracks[row] == url,
                      let cell = list.view(atColumn: 1, row: row, makeIfNecessary: false) as? NSTableCellView else { return }
                cell.textField?.stringValue = name; cell.textField?.toolTip = name
            }
        }
        if let row = index, tracks.indices.contains(row), tracks[row] == url, statusText == previousName {
            statusText = name; refresh()
        }
    }
    private func updateDurationCells(_ url: URL) {
        let durationText = playlistSummary.rowDuration(for: url)
        for list in [table as NSTableView?, embeddedTable].compactMap({ $0 }) {
            list.enumerateAvailableRowViews { _, row in
                guard self.tracks.indices.contains(row), self.tracks[row] == url,
                      let cell = list.view(atColumn: 2, row: row, makeIfNecessary: false) as? NSTableCellView else { return }
                cell.textField?.stringValue = durationText
            }
        }
    }
    private func resetMetadata() {
        metadataEpoch &+= 1; metadataQueue.cancelAllOperations(); metadataPending.removeAll(); metadataCache.removeAll()
        playlistSummary = PlaylistDurationSummary(); summaryRevision = nil; durationScan = []; durationScanIndex = 0; durationProbe = nil
    }
    private func insertionRow(in list: NSTableView, at windowPoint: NSPoint) -> Int {
        let point = list.convert(windowPoint, from: nil)
        let row = list.row(at: point)
        guard row >= 0 else {
            if tracks.isEmpty { return 0 }
            return point.y < list.rect(ofRow: 0).minY ? 0 : tracks.count
        }
        return min(tracks.count, row + (point.y >= list.rect(ofRow: row).midY ? 1 : 0))
    }
    func dropOnPlaylist(_ info: NSDraggingInfo, table list: NSTableView) -> Bool {
        let urls = draggedFileURLs(info)
        guard !urls.isEmpty else { return false }
        return insertFiles(MediaFiles.collect(urls), before: insertionRow(in: list, at: info.draggingLocation), playIfIdle: false)
    }
    func dropOnPlayer(_ info: NSDraggingInfo) -> Bool {
        // If a drop falls through a subview of the embedded playlist, still
        // respect the playlist zone instead of replacing all tracks.
        if let list = embeddedTable, let scroll = list.enclosingScrollView {
            if scroll.bounds.contains(scroll.convert(info.draggingLocation, from: nil)) { return dropOnPlaylist(info, table: list) }
            if let body = layout.playlistBody, base.convert(info.draggingLocation, from: nil).y >= body.y {
                return insertFiles(MediaFiles.collect(draggedFileURLs(info)), before: tracks.count, playIfIdle: false)
            }
        }
        let files = MediaFiles.collect(draggedFileURLs(info))
        guard !files.isEmpty else { return false } // Never erase for an empty/non-audio folder.
        stop(); resetMetadata(); tracks = files; index = nil; statusText = "No track selected"
        playlistRevision &+= 1; persistPlaylist(); reloadPlaylists()
        if ready {
            // Corrupt/unsupported files must not prevent the rest of the
            // dropped folder from starting. No per-file modal error cascade.
            startCandidates(Array(tracks.indices), showError: false)
        } else { statusText = "Audio unavailable"; refresh() }
        return true
    }
    func add(_ urls: [URL]) { _ = insertFiles(MediaFiles.collect(urls), before: tracks.count, playIfIdle: true) }
    @discardableResult private func insertFiles(_ files: [URL], before row: Int, playIfIdle: Bool) -> Bool {
        guard !files.isEmpty else { return false }
        let edit = PlaylistInsertion(count: tracks.count, before: row, inserting: files.count, current: index)
        tracks.insert(contentsOf: files, at: edit.position); index = edit.current
        playlistRevision &+= 1; persistPlaylist(); reloadPlaylists(selection: edit.selection)
        if playIfIdle, ready, !loaded, !opening { start(edit.position) }
        return true
    }
    private func persistPlaylist() {
        prefs.set(tracks.map(PlaybackResume.location), forKey: "tracks")
        saveResume(force: true)
    }
    private func saveResume(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastResumeSave >= 15 else { return }
        lastResumeSave = now
        let bookmark = index.flatMap { row -> PlaybackResume? in
            guard tracks.indices.contains(row) else { return nil }
            return PlaybackResume(row: row, url: tracks[row], position: checkpointPosition, duration: checkpointDuration)
        }
        PlaybackResume.save(bookmark, to: prefs)
    }
    private func updateCheckpoint(_ snapshot: AudioSnapshot, force: Bool = false) {
        guard snapshot.position.isFinite, snapshot.position >= 0 else { return }
        checkpointPosition = snapshot.position; checkpointDuration = snapshot.duration
        saveResume(force: force)
    }
    @objc private func clearPlaylist() { stop(); resetMetadata(); tracks.removeAll(); playlistRevision &+= 1; index = nil; statusText = "No track selected"; persistPlaylist(); reloadPlaylists(); refresh() }
    private func start(_ row: Int, showError: Bool = true, resume: Double = 0) {
        playbackCycle.reset(); startCandidates([row], showError: showError, resume: resume)
    }
    private func startCandidates(_ candidates: [Int], showError: Bool, resume: Double = 0) {
        guard ready, !terminating, let row = candidates.first, tracks.indices.contains(row) else { return }
        timer?.invalidate(); timer = nil; generation &+= 1; loaded = false; opening = true; seeking = false; pendingSeek = nil; pollInFlight = false
        audioState = AudioSnapshot(); duration = -1; index = row
        checkpointPosition = resume
        if resume <= 0 { checkpointDuration = -1 }
        saveResume(force: true)
        let url = tracks[row], token = generation, revision = playlistRevision
        statusText = "Opening: " + displayName(url); requestMetadata(url, priority: true)
        reloadPlaylists(); playbackCycle.mark(row); refresh()
        audioWorker.open(url, token: token, volume: volume, effects: effectsPreferences, preferences: activeAdvanced, resume: resume) { [weak self] result in
            guard let self = self, !self.terminating, self.generation == token else { return }
            self.opening = false
            if let snapshot = result.snapshot {
                self.loaded = true; self.audioState = snapshot; self.duration = snapshot.duration
                self.updateCheckpoint(snapshot, force: true)
                if snapshot.duration >= 0 { self.playlistSummary.record(snapshot.duration, for: url); self.updatePlaylistSummaryLabels() }
                self.statusText = self.displayName(url); self.reloadPlaylists()
                if let row = self.index, self.tracks.indices.contains(row) { self.table.scrollRowToVisible(row); self.embeddedTable?.scrollRowToVisible(row) }
                self.syncRefreshTimer(); self.refresh()
                // Changes made while the worker was opening take effect now.
                self.audioWorker.setVolume(self.effectsPreferences.volume(self.volume), token: token)
                if !result.effectsOK { NSLog("Some configured audio effects are unsupported by the active stream.") }
                if snapshot.state == 0 { self.advance(manual: false) }
            } else if !showError && candidates.count > 1 && self.playlistRevision == revision {
                self.startCandidates(Array(candidates.dropFirst()), showError: false)
            } else {
                if !showError { self.finishPlaylist(); return }
                self.statusText = "Cannot play: " + self.displayName(url)
                self.reloadPlaylists(); self.refresh()
                if showError { self.alert("Cannot play track", "\(url.isFileURL ? url.path : url.absoluteString)\n\(result.error ?? "Unknown audio error")") }
            }
        }
    }
    private func installPlaybackTouchBar(on window: NSWindow) {
        let controls = PlaybackTouchBar(onShow: { [weak self] in
            NSApp.activate(ignoringOtherApps: true); self?.playerWindow.makeKeyAndOrderFront(nil)
        }, onPrevious: { [weak self] in self?.previous() }, onPlay: { [weak self] in self?.togglePlay() },
        onNext: { [weak self] in self?.next() }, onSeek: { [weak self] fraction in
            guard let self = self, self.loaded, self.duration > 0 else { return }
            self.requestSeek(fraction * self.duration)
        })
        window.touchBar = controls.bar
        playbackTouchBars.append(controls)
    }
    // Reuse the normal position refresh while the app owns the active Touch
    // Bar context; do not add a periodic timer of its own.
    private var playbackContextActive: Bool {
        NSApp.isActive && !NSApp.isHidden && (NSApp.keyWindow === playerWindow || NSApp.keyWindow === playlistWindow)
    }
    private var previousAvailable: Bool { ready && !tracks.isEmpty }
    private var nextAvailable: Bool {
        ready && !tracks.isEmpty && ((index ?? -1) + 1 < tracks.count || repeatPlaylist || (shuffle && tracks.count > 1))
    }
    private func handleMediaAction(_ action: SystemNowPlaying.Action) -> Bool {
        guard ready, !terminating else { return false }
        let playing = loaded && (audioState.state == 1 || audioState.state == 2)
        switch action {
        case .play:
            guard !tracks.isEmpty else { return false }; if !playing && !opening { togglePlay() }
        case .pause:
            guard loaded || opening else { return false }; if playing || opening { togglePlay() }
        case .toggle:
            guard !tracks.isEmpty || loaded || opening else { return false }; togglePlay()
        case .stop: guard loaded || opening else { return false }; stop()
        case .previous: guard previousAvailable else { return false }; previous()
        case .next: guard nextAvailable else { return false }; next()
        case .seek(let seconds): guard loaded, duration > 0, seconds.isFinite else { return false }; requestSeek(seconds)
        }
        return true
    }
    private func updatePlaybackTouchBars(playing: Bool, fraction: Double, seekable: Bool) {
        let playable = ready && (!tracks.isEmpty || loaded || opening)
        for controls in playbackTouchBars {
            controls.update(playing: playing, playable: playable, seekable: seekable, previous: previousAvailable, next: nextAvailable, fraction: fraction)
        }
        var media: SystemNowPlaying.State?
        if loaded, let row = index, tracks.indices.contains(row) {
            let url = tracks[row], tags = metadataCache[url]
            let title = tags?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            media = SystemNowPlaying.State(token: generation, title: title.isEmpty ? displayName(url) : title,
                                           artist: title.isEmpty ? "" : tags?.artist ?? "", position: max(0, audioState.position),
                                           duration: duration, rate: audioState.state == 1 && !seeking ? 1 : 0,
                                           paused: !playing, count: tracks.count, index: row)
        }
        systemNowPlaying?.update(media, playable: playable, previous: previousAvailable, next: nextAvailable,
                                 seekable: seekable, force: seeking != lastMediaSeek)
        lastMediaSeek = seeking
    }
    private var playerVisible: Bool { playerWindow?.isVisible == true && playerWindow?.isMiniaturized == false && playerWindow?.occlusionState.contains(.visible) == true && !NSApp.isHidden }
    @objc private func displayAccessibilityChanged(_ notification: Notification) {
        if Thread.isMainThread { syncVisualizer(); syncPlayTint(); syncSeekAnimation() }
        else { DispatchQueue.main.async { [weak self] in self?.syncVisualizer(); self?.syncPlayTint(); self?.syncSeekAnimation() } }
    }
    private func syncVisualizer(state: Int? = nil) {
        let active = state ?? (loaded && !seeking ? audioState.state : 0)
        visualizer?.setMode(VisualizerPattern.mode(state: active, visible: playerVisible, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }
    // Independent of the audio polling timer: while paused we only change a
    // single template icon. Never query BASS or update the playlist on a blink.
    private func syncPlayTint(force: Bool = false) {
        let mode = PlaybackIndicator.mode(state: loaded ? audioState.state : 0,
                                          visible: playerVisible && !terminating,
                                          reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if playTintMode != mode {
            pauseBlinkTimer?.invalidate(); pauseBlinkTimer = nil
            playTintMode = mode; pauseBlinkAccent = true
            if mode == .blink, !terminating, playButton != nil {
                let t = Timer(timeInterval: PlaybackIndicator.halfPeriod, target: self,
                              selector: #selector(pauseBlinkTick), userInfo: nil, repeats: true)
                t.tolerance = 0.05
                RunLoop.main.add(t, forMode: .common); pauseBlinkTimer = t
            }
            updatePlayTint()
        } else if force { updatePlayTint() }
    }
    @objc private func pauseBlinkTick() {
        // Visibility can change between window notifications and timer ticks.
        guard playerVisible, !terminating, loaded, PlaybackIndicator.isPaused(audioState.state),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            syncPlayTint(); return
        }
        guard playTintMode == .blink else { return }
        pauseBlinkAccent.toggle()
        updatePlayTint()
    }
    private func updatePlayTint() {
        guard let button = playButton, let mode = playTintMode else { return }
        switch mode {
        case .neutral: button.contentTintColor = nil
        case .accent: button.contentTintColor = .controlAccentColor
        case .blink: button.contentTintColor = pauseBlinkAccent ? .controlAccentColor : .labelColor
        }
    }
    private func updateCurrentHighlight() {
        let current = loaded ? index : nil
        guard current != highlightedIndex else { return }
        highlightedIndex = current
        for list in [table as NSTableView?, embeddedTable].compactMap({ $0 }) {
            list.enumerateAvailableRowViews { view, row in
                (view as? AccentRowView)?.current = current == row
            }
        }
    }
    private func syncRefreshTimer() {
        guard launched, !rebuilding, !terminating else { return }
        let state = loaded && !seeking ? audioState.state : 0
        syncVisualizer(state: Int(state)); syncPlayTint(); syncSeekAnimation()
        let shouldRun = loaded && !seeking && state != 3 && state != 4
        if !shouldRun { timer?.invalidate(); timer = nil; return }
        // Slow background checkpoint only; no high-frequency hidden-window redraws.
        let foreground = playerVisible || playbackContextActive || !audioState.endSync
        let interval = foreground ? 1.0 / Double(audioPreferences.refreshHz) : 15.0
        if let timer = timer, abs(timer.timeInterval - interval) < 0.001 { return }
        timer?.invalidate(); timer = nil
        let t = Timer(timeInterval: interval, target: self, selector: #selector(tick), userInfo: nil, repeats: true); t.tolerance = interval * 0.15
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    @objc private func tick() {
        guard loaded, !seeking, !pollInFlight else { return }
        pollInFlight = true; let token = generation
        audioWorker.inspect(token: token) { [weak self] snapshot in
            guard let self = self, self.generation == token else { return }
            self.pollInFlight = false
            guard !self.seeking else { return }
            let previousState = self.audioState.state
            self.audioState = snapshot; self.duration = snapshot.duration
            self.updateCheckpoint(snapshot)
            if snapshot.duration >= 0, let row = self.index, self.tracks.indices.contains(row), self.playlistSummary.measurements[self.tracks[row]] != snapshot.duration {
                self.playlistSummary.record(snapshot.duration, for: self.tracks[row]); self.updatePlaylistSummaryLabels(); self.updateDurationCells(self.tracks[row])
            }
            if snapshot.state == 0 { self.advance(manual: false) }
            else if self.playerVisible || self.playbackContextActive || snapshot.state != previousState { self.refresh() } else { self.syncRefreshTimer() }
        }
    }
    func trackEnded(_ token: UInt32) { if loaded && !seeking && token == generation && !terminating { advance(manual: false) } }
    @objc private func togglePlay() {
        guard ready, !terminating else { return }
        if opening { stop(); return }
        if loaded {
            let paused = audioState.state == 1 || audioState.state == 2, token = generation
            audioWorker.setPaused(paused, token: token) { [weak self] snapshot in
                guard let self = self, self.generation == token, self.loaded else { return }
                self.audioState = snapshot; self.updateCheckpoint(snapshot, force: true); self.syncRefreshTimer(); self.refresh()
            }
        } else if !tracks.isEmpty { start(index ?? 0, resume: checkpointPosition) }
    }
    @objc private func stop() {
        timer?.invalidate(); timer = nil; seekAnimationTimer?.invalidate(); seekAnimationTimer = nil; generation &+= 1
        audioWorker.close(token: generation); loaded = false; opening = false; seeking = false; pendingSeek = nil; pollInFlight = false
        audioState = AudioSnapshot(); duration = -1; checkpointPosition = 0; checkpointDuration = -1
        saveResume(force: true); refresh()
    }
    @objc private func previous() { guard !tracks.isEmpty else { return }; start(max(0, (index ?? 0) - 1)) }
    @objc private func next() { advance(manual: true) }
    private func finishPlaylist() {
        stop(); playbackCycle.reset()
        index = tracks.isEmpty ? nil : 0
        statusText = index.map { displayName(tracks[$0]) } ?? "No track selected"
        if let first = tracks.first {
            checkpointDuration = playlistSummary.measurements[first] ?? -1
            requestMetadata(first, priority: true)
        }
        saveResume(force: true)
        reloadPlaylists(selection: tracks.isEmpty ? IndexSet() : IndexSet(integer: 0))
        if !tracks.isEmpty { table.scrollRowToVisible(0); embeddedTable?.scrollRowToVisible(0) }
        refresh()
    }
    private func advance(manual: Bool) {
        guard !tracks.isEmpty else { stop(); return }
        let candidates = playbackCycle.candidates(count: tracks.count, current: index, shuffle: shuffle, repeatPlaylist: repeatPlaylist)
        if !candidates.isEmpty { startCandidates(candidates, showError: manual); return }
        finishPlaylist()
    }
    @objc private func seek(_ sender: NSSlider) { if loaded, duration > 0 { requestSeek(sender.doubleValue * duration) } }
    private func requestSeek(_ seconds: Double) {
        guard loaded, duration > 0, seconds.isFinite else { return }
        let target = min(max(0, seconds), max(0, duration - 0.01))
        audioState.position = target
        if seeking { pendingSeek = target; refresh(); return }
        seeking = true; timer?.invalidate(); timer = nil; refresh()
        let token = generation
        audioWorker.seek(target, token: token) { [weak self] ok, snapshot in
            guard let self = self, self.generation == token, self.loaded else { return }
            self.seeking = false; self.audioState = snapshot; self.duration = snapshot.duration
            self.updateCheckpoint(snapshot, force: true)
            if let next = self.pendingSeek { self.pendingSeek = nil; self.requestSeek(next); return }
            if !ok { NSLog("BASSmac seek failed; stream may not be seekable or buffered yet.") }
            self.audioWorker.setVolume(self.effectsPreferences.volume(self.volume), token: token)
            self.syncRefreshTimer(); self.refresh()
            if snapshot.state == 0 { self.advance(manual: false) }
        }
    }
    @objc private func changeVolume(_ sender: NSSlider) { volume = ControlPosition.clamp(sender.doubleValue); volumeKnob?.updateValue(volume); prefs.set(volume, forKey: "volume"); if !seeking && !opening { audioWorker.setVolume(effectsPreferences.volume(volume), token: generation) } }
    @objc private func toggleMini() { saveNormalDimensions(); compact.toggle(); rebuildPlayer(); saveWindowState() }
    @objc private func togglePlaylist() {
        saveNormalDimensions()
        if playlistDetached {
            // Explicitly asking for the embedded playlist docks it, even in mini mode.
            cancelPlaylistMove(); playlistDetached = false; compact = false; playlistExpanded = true
            playlistWindow.orderOut(nil)
        } else if compact { compact = false; playlistExpanded = true }
        else { playlistExpanded.toggle() }
        rebuildPlayer(animateDrawer: true); saveWindowState()
    }
    @objc private func toggleSeparatePlaylist() { setPlaylistDetached(!playlistDetached) }
    private func setPlaylistDetached(_ detached: Bool, closing: Bool = false) {
        guard detached != playlistDetached else { return }
        // Save the expanded dimensions before collapsing. Do not overwrite
        // the embedded preference while the playlist is detached.
        cancelPlaylistMove(); saveWindowState(); saveNormalDimensions(); playlistDetached = detached
        prefs.set(detached, forKey: "separatePlaylistVisible")
        rebuildPlayer(animateDrawer: true)
        if detached {
            if attachment == nil { attachment = PlaylistAttachment.nearby(main: playerWindow.frame, playlist: playlistWindow.frame) }
            alignAttachedPlaylist(); playlistWindow.makeKeyAndOrderFront(nil)
        }
        else if !closing { playlistWindow.orderOut(nil); playerWindow.makeKeyAndOrderFront(nil) }
        updateWindowButtons(); saveWindowState()
    }
    @objc private func toggleFloating(_ sender: Any) { floating.toggle(); prefs.set(floating, forKey: "floating"); playerWindow.level = floating ? .floating : .normal; updateWindowButtons() }
    private func tintToggle(_ button: NSButton?, enabled: Bool) {
        button?.bezelColor = enabled ? NSColor.controlAccentColor : nil
        // Keep the glyph's normal system contrast against the selected bezel.
        button?.contentTintColor = nil
    }
    private func updateWindowButtons() {
        floatingMenuItem?.state = floating ? .on : .off
        separateMenuItem?.state = playlistDetached ? .on : .off
        tintToggle(settingsButton, enabled: floating)
        settingsButton?.toolTip = "Settings • Right-click: Always on top (\(floating ? "on" : "off"))"
        tintToggle(playlistButton, enabled: playlistDetached)
        playlistButton?.toolTip = "Show / hide playlist • Right-click: Separate playlist (\(playlistDetached ? "on" : "off"))"
    }
    @objc private func toggleRepeat(_ sender: Any) { repeatPlaylist.toggle(); prefs.set(repeatPlaylist, forKey: "repeat"); updateModeControls(); refresh() }
    @objc private func toggleShuffle(_ sender: Any) { shuffle.toggle(); playbackCycle.reset(current: loaded ? index : nil); prefs.set(shuffle, forKey: "shuffle"); updateModeControls(); refresh() }
    private func updateModeControls() {
        repeatMenuItem?.state = repeatPlaylist ? .on : .off; shuffleMenuItem?.state = shuffle ? .on : .off
        for buttons in [embeddedModeButtons, detachedModeButtons].compactMap({ $0 }) {
            for (button, enabled, title) in [(buttons.repeatPlaylist, repeatPlaylist, "Repeat playlist"), (buttons.shuffle, shuffle, "Shuffle")] {
                button.state = enabled ? .on : .off
                tintToggle(button, enabled: enabled)
                button.toolTip = title + (enabled ? " (on)" : " (off)")
            }
        }
    }
    private func format(_ value: Double) -> String { guard value.isFinite, value >= 0, value < Double(Int32.max) else { return "--:--" }; let n = Int(value); return String(format: "%d:%02d", n / 60, n % 60) }
    private func syncSeekAnimation() {
        let animate = loaded && !opening && !seeking && audioState.state == 1 && duration > 0 && playerVisible && !terminating && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animate { seekAnimationTimer?.invalidate(); seekAnimationTimer = nil; return }
        guard seekAnimationTimer == nil else { return }
        let t = Timer(timeInterval: 1.0/30, target: self, selector: #selector(animateSeekThumb), userInfo: nil, repeats: true)
        t.tolerance = 0.008; RunLoop.main.add(t, forMode: .common); seekAnimationTimer = t
    }
    @objc private func animateSeekThumb() {
        guard loaded, !opening, !seeking, audioState.state == 1, duration > 0, playerVisible, !terminating else { syncSeekAnimation(); return }
        guard let slider = seekSlider, !slider.tracking else { return }
        let age = ProcessInfo.processInfo.systemUptime - snapshotTime
        let fraction = SeekProjection.fraction(position: audioState.position, duration: duration, age: age, maxAge: 1.25 / Double(audioPreferences.refreshHz), playing: true)
        // Skip effectively identical animation frames.
        if abs(slider.doubleValue - fraction) * max(1, slider.bounds.width) >= 0.025 || fraction == 1 && slider.doubleValue != 1 { slider.doubleValue = fraction }
    }
    private func refresh() {
        guard titleLabel != nil else { return }
        let displayedTitle = seeking ? "Seeking… " + statusText : statusText
        if titleLabel.stringValue != displayedTitle { titleLabel.stringValue = displayedTitle; titleLabel.toolTip = statusText }
        let pos = loaded ? audioState.position : checkpointPosition
        let displayedDuration = loaded ? duration : checkpointDuration
        let remaining = displayedDuration >= 0 ? max(0, displayedDuration - pos) : -1
        let time = "\(format(pos)) / \(remaining >= 0 ? "-" + format(remaining) : "--:--")"
        if timeLabel.stringValue != time { timeLabel.stringValue = time; timeLabel.toolTip = time }
        let enabled = loaded && duration > 0
        if seekSlider.isEnabled != enabled { seekSlider.isEnabled = enabled }
        let fraction = displayedDuration > 0 && pos.isFinite ? min(1, max(0, pos/displayedDuration)) : 0
        if !seekSlider.tracking {
            let projected = loaded && !seeking && audioState.state == 1 && playerVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? SeekProjection.fraction(position: pos, duration: displayedDuration, age: ProcessInfo.processInfo.systemUptime - snapshotTime, maxAge: 1.25 / Double(audioPreferences.refreshHz), playing: true) : fraction
            if seekSlider.doubleValue != projected { seekSlider.doubleValue = projected }
        }
        syncSeekAnimation()
        let state = loaded && !seeking ? audioState.state : 0
        syncVisualizer(state: Int(state)); updateCurrentHighlight()
        let playing = loaded && (audioState.state == 1 || audioState.state == 2)
        updatePlaybackTouchBars(playing: playing, fraction: fraction, seekable: enabled)
        let iconChanged = previousPlaying != playing
        if iconChanged {
            let image = playing ? pauseIcon : playIcon
            playButton.image = image
            playButton.imagePosition = image == nil ? .noImage : .imageOnly
            playButton.title = playing ? "Ⅱ" : "▶"
            playButton.setAccessibilityLabel(playing ? "Pause" : "Play")
            previousPlaying = playing
        }
        syncPlayTint(force: iconChanged)
    }
    private func alert(_ title: String, _ details: String) { let a = NSAlert(); a.messageText = title; a.informativeText = details; a.runModal() }
}
let app = NSApplication.shared
let controller = PlayerController()
app.setActivationPolicy(.regular)
app.delegate = controller
app.run()
