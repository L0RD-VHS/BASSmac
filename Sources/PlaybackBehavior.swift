import Foundation

// A non-repeating shuffled queue visits each row at most once per cycle.
// A duplicate URL still occupies a distinct row. Edits start a new cycle.
struct PlaybackCycle {
    private(set) var visited = Set<Int>()
    mutating func reset(current: Int? = nil) {
        visited.removeAll(keepingCapacity: true)
        if let current = current { visited.insert(current) }
    }
    mutating func mark(_ row: Int) { visited.insert(row) }
    mutating func candidates(count: Int, current: Int?, shuffle: Bool, repeatPlaylist: Bool) -> [Int] {
        guard count > 0 else { return [] }
        if !shuffle {
            let start = min(count, max(0, (current ?? -1) + 1))
            return Array(start..<count) + (repeatPlaylist ? Array(0..<start) : [])
        }
        if let row = current { mark(row) }
        var remaining = (0..<count).filter { !visited.contains($0) }
        if remaining.isEmpty && repeatPlaylist {
            reset()
            remaining = Array(0..<count)
            if count > 1, let row = current { remaining.removeAll { $0 == row } }
        }
        return remaining.shuffled()
    }
}

// Animate only the seek thumb from a recent confirmed audio snapshot. Never
// ask the decoder for additional positions merely to draw animation frames.
struct SeekProjection {
    static func fraction(position: Double, duration: Double, age: Double, maxAge: Double, playing: Bool) -> Double {
        guard position.isFinite, duration.isFinite, duration > 0 else { return 0 }
        let elapsed = playing && age.isFinite ? max(0, min(age, maxAge)) : 0
        return max(0, min(1, (position + elapsed) / duration))
    }
}

struct PlaylistAttachment: Codable, Equatable {
    enum Edge: String, Codable { case left, right, top, bottom }
    let edge: Edge
    let offset: Double // perpendicular displacement from parent's top or left

    static func nearby(main: CGRect, playlist: CGRect, threshold: Double = 14) -> Self? {
        let xOverlap = min(main.maxX, playlist.maxX) - max(main.minX, playlist.minX)
        let yOverlap = min(main.maxY, playlist.maxY) - max(main.minY, playlist.minY)
        let candidates: [(Edge, Double, Double, Double)] = [
            (.left, abs(playlist.maxX - main.minX), yOverlap, playlist.maxY - main.maxY),
            (.right, abs(playlist.minX - main.maxX), yOverlap, playlist.maxY - main.maxY),
            (.top, abs(playlist.minY - main.maxY), xOverlap, playlist.minX - main.minX),
            (.bottom, abs(playlist.maxY - main.minY), xOverlap, playlist.minX - main.minX)
        ]
        guard let best = candidates.filter({ $0.1 <= threshold && $0.2 >= 32 }).min(by: { $0.1 < $1.1 }) else { return nil }
        return .init(edge: best.0, offset: best.3)
    }
    func playlistFrame(main: CGRect, size: CGSize) -> CGRect {
        let x = main.minX, y = main.maxY
        switch edge {
        case .left: return CGRect(x: x-size.width, y: y+offset-size.height, width: size.width, height: size.height)
        case .right: return CGRect(x: main.maxX, y: y+offset-size.height, width: size.width, height: size.height)
        case .top: return CGRect(x: x+offset, y: y, width: size.width, height: size.height)
        case .bottom: return CGRect(x: x+offset, y: main.minY-size.height, width: size.width, height: size.height)
        }
    }
    // A playlist drag never produces a new main-window frame. Resolve its
    // attachment only after the user finishes moving the playlist.
    static func afterPlaylistMove(main: CGRect, playlist: CGRect, allowSnap: Bool = true) -> Self? {
        guard allowSnap else { return nil }
        return nearby(main: main, playlist: playlist)
    }
    // Main-window movement follows an existing attachment only. Passing near
    // an independent playlist must not pick it up or change its position.
    static func followingFrame(main: CGRect, playlist: CGRect, attachment: Self?) -> CGRect {
        attachment?.playlistFrame(main: main, size: playlist.size) ?? playlist
    }
}

struct WindowPlacement: Codable {
    let display: UInt32?
    let topLeft: CGPoint
    let relativeTopLeft: CGPoint?
    let size: CGSize
    init(frame: CGRect, display: UInt32?, screen: CGRect?) {
        self.display = display; size = frame.size
        topLeft = CGPoint(x: frame.minX, y: frame.maxY)
        relativeTopLeft = screen.map { CGPoint(x: frame.minX - $0.minX, y: frame.maxY - $0.maxY) }
    }
    static func visible(_ rect: CGRect, screens: [CGRect]) -> Bool {
        screens.contains { let r = $0.intersection(rect); return !r.isNull && r.width >= min(100, rect.width) && r.height >= min(40, rect.height) }
    }
    func restoredFrame(size: CGSize, matchingScreen: CGRect?, visibleScreens: [CGRect]) -> CGRect? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let point: CGPoint
        if let screen = matchingScreen, let relative = relativeTopLeft {
            point = CGPoint(x: screen.minX + relative.x, y: screen.maxY + relative.y)
        } else { point = topLeft }
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let rect = CGRect(x: point.x, y: point.y-size.height, width: size.width, height: size.height)
        if Self.visible(rect, screens: visibleScreens) { return rect }
        // If a display vanished, restore a usable position on the remaining screen.
        guard let s = visibleScreens.first else { return nil }
        return CGRect(x: s.midX-size.width/2, y: s.midY-size.height/2, width: size.width, height: size.height)
    }
}
