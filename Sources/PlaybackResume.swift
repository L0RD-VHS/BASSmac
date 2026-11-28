import Foundation

/// A bookmark refers to a playlist occurrence, not just a filename. Store a
/// confirmed decoder position, never a speculative UI seek target.
struct PlaybackResume: Codable, Equatable {
    static let key = "playbackResume.v1"
    let row: Int
    let location: String
    let position: Double
    let duration: Double

    static func location(_ url: URL) -> String { url.isFileURL ? url.path : url.absoluteString }
    init(row: Int, url: URL, position: Double, duration: Double) {
        self.row = row; location = Self.location(url)
        self.duration = duration.isFinite && duration > 0 ? duration : -1
        self.position = url.isFileURL ? Self.offset(position, duration: self.duration) : 0
    }
    static func offset(_ position: Double, duration: Double) -> Double {
        guard position.isFinite, duration.isFinite, duration > 0, position > 0, position < duration else { return 0 }
        return position
    }
    func resolved(in tracks: [URL]) -> PlaybackResume? {
        let match: Int
        if tracks.indices.contains(row), Self.location(tracks[row]) == location { match = row }
        else {
            let matches = tracks.indices.filter { Self.location(tracks[$0]) == location }
            guard matches.count == 1, let unique = matches.first else { return nil }
            match = unique
        }
        return PlaybackResume(row: match, url: tracks[match], position: position, duration: duration)
    }
    static func load(_ defaults: UserDefaults, tracks: [URL]) -> PlaybackResume? {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return value.resolved(in: tracks)
    }
    static func save(_ value: PlaybackResume?, to defaults: UserDefaults) {
        if let value = value, let data = try? JSONEncoder().encode(value) {
            if defaults.data(forKey: key) != data { defaults.set(data, forKey: key) }
        } else { defaults.removeObject(forKey: key) }
    }
}

/// Shared value maths for the rotary control and Touch Bar geometry.
enum ControlPosition {
    static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }
    static func dragVolume(initial: Double, dx: Double, dy: Double) -> Double {
        clamp(initial + (dx + dy) / 160)
    }
    static func wheelVolume(initial: Double, delta: Double, precise: Bool) -> Double {
        clamp(initial + delta * (precise ? 0.004 : 0.04))
    }
    static func knobAngle(_ value: Double) -> Double { 225 - 270 * clamp(value) }
    static func scrubberX(_ value: Double, width: Double) -> Double { 2 + max(0, width - 4) * clamp(value) }
    static func scrubberFraction(_ x: Double, width: Double) -> Double {
        guard width > 4 else { return 0 }
        return clamp((x - 2) / (width - 4))
    }
}
