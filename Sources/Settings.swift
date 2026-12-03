import AppKit

private final class SettingsView: NSView { override var isFlipped: Bool { true } }
private func settingsLabel(_ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 20, secondary: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: title); l.frame = NSRect(x: x, y: y, width: w, height: h)
    l.font = .systemFont(ofSize: secondary ? 11 : 13); l.textColor = secondary ? .secondaryLabelColor : .labelColor; return l
}
private func settingsButton(_ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action); b.bezelStyle = .rounded; b.frame = NSRect(x: x, y: y, width: w, height: 28); return b
}
final class AudioSettingsView: NSObject {
    let view: NSView = SettingsView(frame: NSRect(x: 0, y: 0, width: 508, height: 540))
    private var numbers: [String: NSTextField] = [:]
    private var popups: [String: NSPopUpButton] = [:]
    private let stopBack = NSButton(checkboxWithTitle: "Stop tracker loops on backward jumps (always enabled)", target: nil, action: nil)
    private let feedback = NSTextField(wrappingLabelWithString: "Audio changes take effect after restarting the player. UI refresh applies immediately.")
    private let diagnostic = NSTextField(wrappingLabelWithString: "")
    private let onSave: (AudioPreferences) -> Void
    private let measureAudio: (@escaping (String) -> Void) -> Void
    init(preferences: AudioPreferences, onSave: @escaping (AudioPreferences) -> Void, measure measureCallback: @escaping (@escaping (String) -> Void) -> Void) {
        self.onSave = onSave; self.measureAudio = measureCallback; super.init()
        func heading(_ title: String, _ y: CGFloat) {
            let l = settingsLabel(title, 16, y, 470); l.font = .boldSystemFont(ofSize: 13); view.addSubview(l)
        }
        func number(_ key: String, _ title: String, _ range: String, _ y: CGFloat) {
            view.addSubview(settingsLabel(title, 16, y+3, 242))
            let f = NSTextField(frame: NSRect(x: 260, y: y, width: 76, height: 24)); f.alignment = .right; f.setAccessibilityLabel(title); view.addSubview(f); numbers[key] = f
            view.addSubview(settingsLabel(range, 343, y+3, 150, secondary: true))
        }
        func popup(_ key: String, _ title: String, _ values: [(Int,String)], _ y: CGFloat) {
            view.addSubview(settingsLabel(title, 16, y+3, 242))
            let p = NSPopUpButton(frame: NSRect(x: 260, y: y, width: 232, height: 26), pullsDown: false); p.setAccessibilityLabel(title)
            for (v,t) in values { p.addItem(withTitle: t); p.lastItem?.tag = v }; view.addSubview(p); popups[key] = p
        }
        heading("Audio buffering and resampling", 12)
        number("buffer", "Playback buffer", "50–5000 ms", 36)
        number("period", "Buffer update interval", "5–100 ms", 65)
        number("threads", "Buffer update threads", "1–4", 94)
        number("device", "Requested device update period", "5–100 ms", 123)
        popup("src", "Sample-rate conversion quality", [(0,"Linear (fastest)"),(1,"8-point sinc"),(2,"16-point sinc (default)"),(3,"32-point sinc"),(4,"64-point sinc")], 152)
        heading("Tracker modules (XM, MOD, IT, S3M…)", 188)
        popup("rate", "Module rendering sample rate", [(0,"Follow output device"),(22050,"22,050 Hz"),(44100,"44,100 Hz"),(48000,"48,000 Hz"),(96000,"96,000 Hz")], 213)
        popup("interpolation", "Module sample interpolation", [(0,"None (nearest)"),(1,"Linear"),(2,"Sinc (higher CPU)")], 242)
        popup("ramp", "Volume / pan ramping", [(0,"Off"),(1,"Normal"),(2,"Sensitive")], 271)
        number("amp", "Module amplification", "0–100 (50 default)", 300)
        number("sep", "Module pan separation", "0–100 (50 linear)", 329)
        stopBack.frame = NSRect(x: 16, y: 358, width: 476, height: 24); view.addSubview(stopBack)
        popup("refresh", "Visible playback UI refresh", [(1,"1 Hz (efficient)"),(2,"2 Hz"),(4,"4 Hz (smooth)")], 389)
        feedback.frame = NSRect(x: 16, y: 423, width: 476, height: 36); feedback.font = .systemFont(ofSize: 11); feedback.textColor = .secondaryLabelColor; view.addSubview(feedback)
        diagnostic.frame = NSRect(x: 16, y: 464, width: 476, height: 38); diagnostic.font = .monospacedSystemFont(ofSize: 11, weight: .regular); diagnostic.textColor = .secondaryLabelColor; view.addSubview(diagnostic)
        view.addSubview(settingsButton("Measure BASS", 12, 506, 130, self, #selector(AudioSettingsView.measure)))
        view.addSubview(settingsButton("Defaults", 302, 506, 86, self, #selector(reset)))
        view.addSubview(settingsButton("Apply", 396, 506, 96, self, #selector(save)))
        load(preferences)
    }
    func load(_ p: AudioPreferences) {
        for (key, value) in [("buffer",p.buffer),("period",p.updatePeriod),("threads",p.updateThreads),("device",p.devicePeriod),("amp",p.amplification),("sep",p.separation)] { numbers[key]?.integerValue = value }
        for (key, value) in [("src",p.src),("rate",p.moduleRate),("interpolation",p.interpolation),("ramp",p.ramping),("refresh",p.refreshHz)] { popups[key]?.selectItem(withTag: value) }
        stopBack.state = .on; stopBack.isEnabled = false; stopBack.toolTip = "Tracker modules play once; backward jumps stop playback. Some songs with intentional backward jumps may end early."
    }
    @objc private func reset() { load(AudioPreferences()); feedback.stringValue = "Defaults loaded. Click Apply to save."; feedback.textColor = .secondaryLabelColor }
    @objc private func measure() {
        diagnostic.stringValue = "Measuring…"; measureAudio { [weak self] value in self?.diagnostic.stringValue = value }
    }
    @objc private func save() {
        view.window?.makeFirstResponder(nil)
        func value(_ key: String) -> Int { Int(numbers[key]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? -1 }
        func tag(_ key: String) -> Int { popups[key]?.selectedItem?.tag ?? -1 }
        let p = AudioPreferences(buffer: value("buffer"), updatePeriod: value("period"), updateThreads: value("threads"), devicePeriod: value("device"), src: tag("src"), moduleRate: tag("rate"), interpolation: tag("interpolation"), ramping: tag("ramp"), amplification: value("amp"), separation: value("sep"), stopBack: stopBack.state == .on, refreshHz: tag("refresh"))
        guard p.valid else { feedback.stringValue = "Invalid setting. Check the displayed ranges; playback buffer must exceed the update interval by at least 30 ms."; feedback.textColor = .systemRed; return }
        onSave(p); feedback.stringValue = "Saved. UI refresh is updated now; BASS settings take effect after restarting."; feedback.textColor = .secondaryLabelColor
    }
}

extension PlaybackShortcut {
    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= Self.command }; if flags.contains(.shift) { mask |= Self.shift }
        if flags.contains(.option) { mask |= Self.option }; if flags.contains(.control) { mask |= Self.control }
        let code = UInt32(event.keyCode)
        let specials: [UInt32:String] = [49:"Space",36:"↩",48:"Tab",51:"⌫",117:"⌦",53:"Esc",123:"←",124:"→",125:"↓",126:"↑",115:"Home",119:"End",116:"Page Up",121:"Page Down",122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"]
        self.init(key: code, modifiers: mask, label: specials[code] ?? (event.charactersIgnoringModifiers?.uppercased() ?? "Key \(code)"))
    }
    var reserved: Bool {
        if [48,51,53,117,36].contains(key) && modifiers == 0 { return true }
        // Preserve standard app commands and editing shortcuts.
        if modifiers == Self.command && [0,6,7,8,9,12,13,31,37,40,46,43,45,17,4,49].contains(key) { return true }
        return false
    }
}
final class HotkeySettingsView: NSObject {
    let view: NSView = SettingsView(frame: NSRect(x: 0, y: 0, width: 508, height: 540))
    private(set) var preferences: ShortcutPreferences
    private var recording: PlaybackAction?
    private var buttons: [PlaybackAction: NSButton] = [:]
    private let global = NSButton(checkboxWithTitle: "Enable system-wide playback shortcuts", target: nil, action: nil)
    private let message = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let onChange: (ShortcutPreferences) -> Void
    init(preferences: ShortcutPreferences, onChange: @escaping (ShortcutPreferences) -> Void) {
        self.preferences = preferences; self.onChange = onChange; super.init()
        let intro = NSTextField(wrappingLabelWithString: "Click a shortcut to record a new combination. Use Clear to disable it. Escape cancels recording.")
        intro.frame = NSRect(x: 16, y: 16, width: 476, height: 44); intro.font = .systemFont(ofSize: 12); view.addSubview(intro)
        for (i, action) in PlaybackAction.allCases.enumerated() {
            let y = CGFloat(72+i*36)
            view.addSubview(settingsLabel(action.title, 16, y+4, 230))
            let b = settingsButton("", 245, y, 158, self, #selector(record(_:))); b.tag = action.rawValue; b.setAccessibilityLabel("Record \(action.title)"); view.addSubview(b); buttons[action] = b
            let c = settingsButton("Clear", 411, y, 80, self, #selector(clear(_:))); c.tag = action.rawValue; view.addSubview(c)
        }
        global.frame = NSRect(x: 16, y: 372, width: 476, height: 24); global.target = self; global.action = #selector(changeGlobal); view.addSubview(global)
        let note = NSTextField(wrappingLabelWithString: "Global shortcuts require Control, Option, Command or an F-key. Bare Space stays local. Choose uncommon combinations: global keys can intercept other apps’ shortcuts. Registration is paused while Settings has focus.")
        note.frame = NSRect(x: 16, y: 402, width: 476, height: 49); note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor; view.addSubview(note)
        message.frame = NSRect(x: 16, y: 454, width: 476, height: 36); message.font = .systemFont(ofSize: 11); view.addSubview(message)
        status.frame = NSRect(x: 16, y: 490, width: 340, height: 44); status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor; view.addSubview(status)
        view.addSubview(settingsButton("Restore defaults", 358, 506, 134, self, #selector(reset)))
        update()
    }
    private func update() {
        for (a,b) in buttons { b.title = recording == a ? "Press keys…" : preferences.bindings[a]?.display ?? "Not assigned" }
        global.state = preferences.global ? .on : .off
    }
    func report(_ text: String) { status.stringValue = text }
    func cancelRecording() { if recording != nil { recording = nil; message.stringValue = "Recording cancelled."; update() } }
    @objc private func record(_ sender: NSButton) { recording = PlaybackAction(rawValue: sender.tag); message.stringValue = "Press the desired shortcut now."; message.textColor = .secondaryLabelColor; update() }
    @objc private func clear(_ sender: NSButton) { if let action = PlaybackAction(rawValue: sender.tag) { recording = nil; preferences.bindings.removeValue(forKey: action); changed() } }
    @objc private func changeGlobal() { preferences.global = global.state == .on; changed() }
    @objc private func reset() { recording = nil; preferences = ShortcutPreferences(); changed() }
    private func changed() { status.stringValue = preferences.global ? "Registration checked when leaving Settings." : "Global shortcuts disabled."; message.stringValue = "Saved."; message.textColor = .secondaryLabelColor; onChange(preferences); update() }
    func capture(_ event: NSEvent) -> Bool {
        guard let action = recording else { return false }
        if event.keyCode == 53 { cancelRecording(); return true }
        let shortcut = PlaybackShortcut(event: event)
        if shortcut.reserved || (!shortcut.globalEligible && shortcut.key != 49) { message.stringValue = "Choose a modified shortcut, F-key, or Space. Standard editing shortcuts are reserved."; message.textColor = .systemRed; return true }
        if preferences.bindings.contains(where: { $0.key != action && $0.value.matches(shortcut) }) { message.stringValue = "That shortcut is already assigned to another action."; message.textColor = .systemRed; return true }
        recording = nil; preferences.bindings[action] = shortcut; changed(); return true
    }
}

final class SettingsPanel: NSObject, NSWindowDelegate, NSTabViewDelegate {
    let window: NSWindow
    let network: NetworkSettingsView
    let addons: AddonSettingsView
    let effects: EffectsSettingsView
    let audio: AudioSettingsView
    let hotkeys: HotkeySettingsView
    private let tabs: NSTabView
    private var tabButtons: [NSButton] = []
    private let tabNames = ["Audio", "Output & Network", "Effects", "Add-ons", "Hotkeys"]
    private let onFocus: (Bool) -> Void
    init(audioPreferences: AudioPreferences, advancedPreferences: AdvancedPreferences, effectsPreferences: EffectsPreferences, addonStatus: [String: String], outputs: [OutputDevice], shortcuts: ShortcutPreferences, onAdvanced: @escaping (AdvancedPreferences) -> Void, onEffects: @escaping (EffectsPreferences) -> Void, measure: @escaping (@escaping (String) -> Void) -> Void, onAudio: @escaping (AudioPreferences) -> Void, onShortcuts: @escaping (ShortcutPreferences) -> Void, onFocus: @escaping (Bool) -> Void) {
        self.onFocus = onFocus
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 604), styleMask: [.titled,.closable], backing: .buffered, defer: false)
        tabs = NSTabView(frame: NSRect(x: 21, y: 10, width: 508, height: 540))
        let model = AdvancedSettingsModel(advancedPreferences, onSave: onAdvanced)
        network = NetworkSettingsView(model: model, outputs: outputs); addons = AddonSettingsView(model: model, status: addonStatus); effects = EffectsSettingsView(preferences: effectsPreferences, onSave: onEffects)
        audio = AudioSettingsView(preferences: audioPreferences, onSave: onAudio, measure: measure); hotkeys = HotkeySettingsView(preferences: shortcuts, onChange: onShortcuts)
        super.init(); window.title = "Settings"; window.isReleasedWhenClosed = false; window.delegate = self
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 550, height: 604)); window.contentView = container; container.addSubview(tabs)
        // Avoid NSTabView's compressed native tab strip under Tahoe. Keep the
        // actual content container, but provide spaced, individually clipped
        // native buttons with their own selection state and no shared bezel.
        tabs.tabViewType = .noTabsNoBorder
        tabs.delegate = self
        for (name, child) in [("Audio", audio.view), ("Output & Network", network.view), ("Effects", effects.view), ("Add-ons", addons.view), ("Hotkeys", hotkeys.view)] {
            let item = NSTabViewItem(identifier: name); item.label = name
            let holder = NSView(frame: NSRect(x: 0, y: 0, width: 508, height: 540)); item.view = holder
            child.frame.origin = .zero; child.autoresizingMask = [.minYMargin]
            holder.addSubview(child); tabs.addTabViewItem(item)
        }
        let header = NSView(frame: NSRect(x: 12, y: 558, width: 526, height: 36))
        container.addSubview(header)
        for (i, name) in tabNames.enumerated() {
            let f = PlayerLayout.settingsTabFrames[i]
            let slot = NSView(frame: NSRect(x: f.x, y: f.y, width: f.w, height: f.h))
            slot.wantsLayer = true; slot.layer?.masksToBounds = true
            header.addSubview(slot)
            let b = NSButton(title: name, target: self, action: #selector(selectTab(_:)))
            b.frame = slot.bounds.insetBy(dx: 2, dy: 2); b.bezelStyle = .rounded
            b.controlSize = .regular; b.font = .systemFont(ofSize: 12, weight: .medium)
            b.setButtonType(.pushOnPushOff); b.tag = i; b.setAccessibilityLabel(name)
            slot.addSubview(b); tabButtons.append(b)
        }
        updateTabButtons(); window.center()
    }
    @objc private func selectTab(_ sender: NSButton) {
        guard tabNames.indices.contains(sender.tag) else { return }
        tabs.selectTabViewItem(withIdentifier: tabNames[sender.tag]); updateTabButtons()
    }
    private func updateTabButtons() {
        let selected = tabs.selectedTabViewItem?.identifier as? String
        for (i, button) in tabButtons.enumerated() { button.state = selected == tabNames[i] ? .on : .off }
    }
    func show(_ name: String) { tabs.selectTabViewItem(withIdentifier: name); updateTabButtons(); window.makeKeyAndOrderFront(nil) }
    func capture(_ event: NSEvent) -> Bool { window.isKeyWindow && hotkeys.capture(event) }
    func windowDidBecomeKey(_ notification: Notification) { onFocus(true) }
    func windowDidResignKey(_ notification: Notification) { hotkeys.cancelRecording(); onFocus(false) }
    func windowWillClose(_ notification: Notification) { hotkeys.cancelRecording(); onFocus(false) }
    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) { hotkeys.cancelRecording(); updateTabButtons() }
}
