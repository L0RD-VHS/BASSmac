import Foundation

struct AudioPreferences: Codable, Equatable {
    var buffer = 500
    var updatePeriod = 100
    var updateThreads = 1
    var devicePeriod = 20
    var src = 2
    var moduleRate = 0 // 0 follows current device rate
    var interpolation = 1 // nearest, linear, sinc
    var ramping = 1 // off, normal, sensitive
    var amplification = 50
    var separation = 50
    var stopBack = true
    var refreshHz = 1
    static let key = "audioPreferencesV04"
    static func load(_ defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let p = try? JSONDecoder().decode(Self.self, from: data), p.valid else { return Self() }; var updated = p; updated.stopBack = true; return updated
    }
    func save(_ defaults: UserDefaults) { if valid, let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }
    var valid: Bool {
        (50...5000).contains(buffer) && (5...100).contains(updatePeriod) && buffer >= updatePeriod + 30 && (1...4).contains(updateThreads) && (5...100).contains(devicePeriod) && (0...4).contains(src) && [0, 22050, 44100, 48000, 96000].contains(moduleRate) && (0...2).contains(interpolation) && (0...2).contains(ramping) && (0...100).contains(amplification) && (0...100).contains(separation) && [1,2,4].contains(refreshHz)
    }
}

// Transform rows by position (not by URL); repeated files remain distinct entries.
enum PlaylistEdit {
    static func removal(count: Int, rows: IndexSet, current: Int?) -> (order: [Int], current: Int?, selection: IndexSet) {
        let valid = rows.intersection(IndexSet(integersIn: 0..<count))
        let order = (0..<count).filter { !valid.contains($0) }
        let mapped = current.flatMap { order.firstIndex(of: $0) }
        let target = current.flatMap { valid.contains($0) ? $0 : nil } ?? valid.first
        let next = target.map { row in min(row - valid.filter { $0 < row }.count, max(0, order.count - 1)) }
        return (order, mapped, !order.isEmpty && next != nil ? IndexSet(integer: next!) : IndexSet())
    }
    static func move(count: Int, rows: IndexSet, before: Int, current: Int?) -> (order: [Int], current: Int?, selection: IndexSet) {
        let selected = rows.intersection(IndexSet(integersIn: 0..<count))
        let target = min(count, max(0, before))
        var order = (0..<count).filter { !selected.contains($0) }
        let insertion = target - selected.filter { $0 < target }.count
        order.insert(contentsOf: selected, at: insertion)
        return (order, current.flatMap { order.firstIndex(of: $0) }, IndexSet(integersIn: insertion..<(insertion+selected.count)))
    }
}

enum PlaybackAction: Int, CaseIterable, Codable {
    case playPause = 1, stop, previous, next, volumeUp, volumeDown, seekBack, seekForward
    var title: String {
        switch self { case .playPause: return "Play / pause"; case .stop: return "Stop"; case .previous: return "Previous track"; case .next: return "Next track"; case .volumeUp: return "Volume up"; case .volumeDown: return "Volume down"; case .seekBack: return "Seek back 5 s"; case .seekForward: return "Seek forward 5 s" }
    }
}
struct PlaybackShortcut: Codable, Equatable, Hashable {
    // Carbon modifier bit values; stored with hardware key codes, independent of layout.
    static let command: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048, control: UInt32 = 4096
    var key: UInt32
    var modifiers: UInt32
    var label: String
    var display: String { (modifiers & Self.control != 0 ? "⌃" : "") + (modifiers & Self.option != 0 ? "⌥" : "") + (modifiers & Self.shift != 0 ? "⇧" : "") + (modifiers & Self.command != 0 ? "⌘" : "") + label }
    var globalEligible: Bool { modifiers & (Self.command | Self.option | Self.control) != 0 || [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90].contains(key) }
    func matches(_ other: Self) -> Bool { key == other.key && modifiers == other.modifiers }
}
struct ShortcutPreferences: Codable, Equatable {
    var global = false
    var bindings: [PlaybackAction: PlaybackShortcut] = [
        .playPause: .init(key: 49, modifiers: 0, label: "Space"),
        .stop: .init(key: 47, modifiers: 256, label: "."),
        .previous: .init(key: 123, modifiers: 256, label: "←"),
        .next: .init(key: 124, modifiers: 256, label: "→"),
        .volumeUp: .init(key: 126, modifiers: 256, label: "↑"),
        .volumeDown: .init(key: 125, modifiers: 256, label: "↓"),
        .seekBack: .init(key: 123, modifiers: 2048, label: "←"),
        .seekForward: .init(key: 124, modifiers: 2048, label: "→")]
    static let key = "playbackShortcutsV04"
    static func load(_ defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let p = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }; return p
    }
    func save(_ defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }
}
