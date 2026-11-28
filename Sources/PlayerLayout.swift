import Foundation

struct PlayerFrame {
    let x: Double
    let y: Double
    let w: Double
    let h: Double
    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }
}
struct PlayerLayout {
    let width: Double
    let height: Double
    let collapsedHeight: Double?
    let controls: [String: PlayerFrame]
    var playlistBody: PlayerFrame? { controls["playlistBody"] }
    func visibleHeight(playlistExpanded: Bool) -> Double {
        playlistExpanded ? height : (collapsedHeight ?? height)
    }
    static func embeddedPlaylistVisible(compact: Bool, expanded: Bool, detached: Bool) -> Bool {
        !compact && expanded && !detached
    }
    // Separate slots with 8 pt gaps; highlights cannot bleed into a neighbor.
    static let settingsTabFrames: [PlayerFrame] = [
        PlayerFrame(0, 0, 80, 36), PlayerFrame(88, 0, 146, 36),
        PlayerFrame(242, 0, 84, 36), PlayerFrame(334, 0, 90, 36),
        PlayerFrame(432, 0, 94, 36)
    ]
    // Width for right-aligned, monospaced playlist numbers including the dot.
    static func numberColumnWidth(trackCount: Int) -> Double {
        max(24, Double(String(max(1, trackCount)).count) * 8 + 12)
    }
    static let rightAnchored: Set<String> = ["time", "volume", "playlist", "mini", "settings"]
    static let stretchesHorizontally: Set<String> = ["title", "seek"]
    func resizedFrame(_ key: String, width newWidth: Double, height newHeight: Double) -> PlayerFrame {
        let f = controls[key]!, delta = newWidth - width
        if key == "playlistBody" { return PlayerFrame(f.x, f.y, newWidth - 16, max(0, newHeight - f.y - 34)) }
        return PlayerFrame(f.x + (Self.rightAnchored.contains(key) ? delta : 0), f.y, f.w + (Self.stretchesHorizontally.contains(key) ? delta : 0), f.h)
    }
    // Identical button sizes on both sides of the playlist footer. The right
    // group is pinned to the right edge, the left group to the left edge.
    static let footerOrder = ["add", "remove", "shuffle", "repeat"]
    static func playlistFooterFrames(width: Double, height: Double, flipped: Bool) -> [String: PlayerFrame] {
        let y = flipped ? height - 30 : 3.0
        return [
            "add": PlayerFrame(8, y, 28, 24),
            "remove": PlayerFrame(37, y, 28, 24),
            "summary": PlayerFrame(71, flipped ? y + 7 : y - 1, max(0, width - 142), 18),
            "shuffle": PlayerFrame(width - 65, y, 28, 24),
            "repeat": PlayerFrame(width - 36, y, 28, 24),
        ]
    }
    static let normal = PlayerLayout(width: 358, height: 292, collapsedHeight: 84, controls: [
        "title": PlayerFrame(8, 5, 174, 19),
        "time": PlayerFrame(184, 5, 118, 19),
        "seek": PlayerFrame(8, 29, 294, 22),
        "volume": PlayerFrame(310, 5, 40, 40),
        "previous": PlayerFrame(8, 53, 29, 25),
        "play": PlayerFrame(38, 53, 32, 25),
        "stop": PlayerFrame(71, 53, 29, 25),
        "next": PlayerFrame(101, 53, 29, 25),
        "playlist": PlayerFrame(261, 53, 28, 25),
        "mini": PlayerFrame(290, 53, 28, 25),
        "settings": PlayerFrame(319, 53, 31, 25),
        "playlistBody": PlayerFrame(8, 88, 342, 170),
    ])
    static let mini: PlayerLayout = {
        let width = 276.0
        let controls: [String: PlayerFrame] = [
            "title": PlayerFrame(8, 3, 105, 18),
            "time": PlayerFrame(115, 3, 113, 18),
            "seek": PlayerFrame(8, 23, 220, 18),
            "volume": PlayerFrame(236, 5, 32, 32),
            "previous": PlayerFrame(8, 42, 29, 23),
            "play": PlayerFrame(38, 42, 31, 23),
            "stop": PlayerFrame(70, 42, 29, 23),
            "next": PlayerFrame(100, 42, 29, 23),
            "playlist": PlayerFrame(181, 42, 28, 23),
            "mini": PlayerFrame(210, 42, 28, 23),
            "settings": PlayerFrame(239, 42, 29, 23),
        ]
        return PlayerLayout(width: width, height: 68, collapsedHeight: nil, controls: controls)
    }()
}
