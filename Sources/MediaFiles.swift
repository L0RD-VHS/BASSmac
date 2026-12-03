import Foundation

// File-system enumeration does not open audio decoders or read metadata.
// A suffix is only a candidate, not a guarantee of decoder availability.
struct MediaFiles {
    static let extensions: Set<String> = ["mp3", "mp2", "mp1", "mpa", "wav", "wave", "aif", "aiff", "aifc", "caf", "au", "snd", "ogg", "oga", "opus", "flac", "m4a", "m4b", "mp4", "aac", "alac", "ac3", "wma", "webm", "mka", "mkv", "ape", "wv", "mpc", "mpp", "mp+", "tta", "spx", "dsf", "dff", "mid", "midi", "kar", "rmi", "xm", "it", "s3m", "mod", "fst", "mtm", "umx", "mo3"]
    static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]

    static func collect(_ urls: [URL], manager: FileManager = .default) -> [URL] {
        var result: [URL] = []
        for url in urls where url.isFileURL {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true && values.isSymbolicLink != true && values.isPackage != true {
                // Sort by relative path, using natural numeric ordering (2 before 10).
                var children: [URL] = []
                if let enumerator = manager.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    for case let file as URL in enumerator {
                        guard let attrs = try? file.resourceValues(forKeys: keys) else { continue }
                        if attrs.isSymbolicLink == true || attrs.isPackage == true { enumerator.skipDescendants(); continue }
                        if attrs.isRegularFile == true && extensions.contains(file.pathExtension.lowercased()) { children.append(file) }
                    }
                }
                children.sort { a, b in
                    let order = a.path.localizedStandardCompare(b.path)
                    return order == .orderedSame ? a.path < b.path : order == .orderedAscending
                }
                result.append(contentsOf: children)
            } else if values.isRegularFile == true && extensions.contains(url.pathExtension.lowercased()) {
                result.append(url)
            }
        }
        return result
    }
}

struct TrackMetadata: Equatable {
    var artist: String = ""
    var title: String = ""

    private static func clean(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    }
    func displayName(fallback: String) -> String {
        let a = Self.clean(artist), t = Self.clean(title)
        if a.isEmpty { return t.isEmpty ? fallback : t }
        return a + " — " + (t.isEmpty ? fallback : t)
    }
}

struct PlaylistInsertion {
    let position: Int
    let current: Int?
    let selection: IndexSet
    init(count: Int, before row: Int, inserting newCount: Int, current old: Int?) {
        let insertion = max(0, min(row, count))
        position = insertion
        current = old.map { $0 >= insertion ? $0 + newCount : $0 }
        selection = IndexSet(integersIn: insertion..<(insertion + newCount))
    }
}

func seekFraction(x: Double, lower: Double, upper: Double) -> Double {
    guard x.isFinite, lower.isFinite, upper.isFinite, upper > lower else { return 0 }
    return min(1, max(0, (x - lower) / (upper - lower)))
}

// Native FLAC fallback for systems where CoreAudio decodes FLAC but does not
// expose its Vorbis comments through BASS. Read only the metadata blocks.
struct FLACMetadata {
    static func read(_ url: URL) -> TrackMetadata {
        guard let file = try? FileHandle(forReadingFrom: url) else { return .init() }
        defer { try? file.close() }
        do {
            guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { return .init() }
            // Bound traversal and tag allocation; skip pictures without reading them.
            for _ in 0..<256 {
                guard let header = try file.read(upToCount: 4), header.count == 4 else { break }
                let bytes = Array(header), type = bytes[0] & 0x7f
                let length = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
                if type == 4 && length <= 4 * 1024 * 1024 {
                    guard let block = try file.read(upToCount: length), block.count == length else { break }
                    return comments(Array(block))
                }
                try file.seek(toOffset: try file.offset() + UInt64(length))
                if bytes[0] & 0x80 != 0 { break }
            }
        } catch { return .init() }
        return .init()
    }
    static func comments(_ bytes: [UInt8]) -> TrackMetadata {
        var cursor = 0, result = TrackMetadata()
        func readLength() -> Int? {
            guard bytes.count - cursor >= 4 else { return nil }
            let n = Int(bytes[cursor]) | Int(bytes[cursor+1]) << 8 | Int(bytes[cursor+2]) << 16 | Int(bytes[cursor+3]) << 24
            cursor += 4; return n
        }
        guard let vendor = readLength(), vendor <= bytes.count - cursor else { return result }
        cursor += vendor
        guard let count = readLength() else { return result }
        for _ in 0..<min(count, 100000) {
            guard let length = readLength(), length <= bytes.count - cursor else { break }
            let text = String(decoding: bytes[cursor..<(cursor + length)], as: UTF8.self); cursor += length
            guard let equals = text.firstIndex(of: "=") else { continue }
            let key = text[..<equals].uppercased(), value = String(text[text.index(after: equals)...])
            if key == "ARTIST", result.artist.isEmpty { result.artist = value }
            if key == "TITLE", result.title.isEmpty { result.title = value }
            if !result.artist.isEmpty && !result.title.isEmpty { break }
        }
        return result
    }
}

// Aggregate unique files once, but count duplicate playlist entries separately.
// A nil measurement is pending; a negative duration is unavailable, not zero.
struct PlaylistDurationSummary {
    private(set) var counts: [URL: Int] = [:]
    private(set) var measurements: [URL: Double] = [:]
    private(set) var count = 0
    private(set) var known = 0
    private(set) var pending = 0
    private(set) var seconds = 0.0
    var unknown: Int { count - known - pending }
    mutating func replaceTracks(_ tracks: [URL]) {
        counts = [:]; count = tracks.count; known = 0; pending = 0; seconds = 0
        for url in tracks { counts[url, default: 0] += 1 }
        measurements = measurements.filter { counts[$0.key] != nil }
        for (url, n) in counts {
            if let value = measurements[url] {
                if value >= 0 { known += n; seconds += value * Double(n) }
            } else if url.isFileURL { pending += n }
        }
    }
    mutating func record(_ raw: Double, for url: URL) {
        guard let n = counts[url] else { return }
        let value = raw.isFinite && raw >= 0 && raw < Double(Int32.max) ? raw : -1
        if let old = measurements[url] {
            if old >= 0 { known -= n; seconds -= old * Double(n) }
        } else if url.isFileURL { pending -= n }
        measurements[url] = value
        if value >= 0 { known += n; seconds += value * Double(n) }
        seconds = max(0, seconds)
    }
    private var wholeSeconds: Int { Int(min(Double(Int.max / 2), max(0, seconds.rounded(.down)))) }
    func rowDuration(for url: URL) -> String {
        guard let seconds = measurements[url], seconds.isFinite, seconds >= 0 else { return url.isFileURL && measurements[url] == nil ? "…" : "—" }
        let n = Int(seconds)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n/3600, n/60%60, n%60) : String(format: "%d:%02d", n/60, n%60)
    }
    var compactDuration: String {
        let t = wholeSeconds, h = t / 3600, m = t / 60 % 60, s = t % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m \(s)s"
    }
    var text: String {
        let prefix = "\(count) \(count == 1 ? "track" : "tracks") · "
        if count == 0 { return prefix + "0m" }
        if known == 0 { return prefix + (pending > 0 ? "…" : "Unknown") }
        return prefix + (known < count ? "≥" : "") + compactDuration + (pending > 0 ? "…" : "")
    }
    var detail: String {
        let t = wholeSeconds
        let full = String(format: "%lld:%02lld:%02lld", Int64(t/3600), Int64(t/60%60), Int64(t%60))
        return "\(count) tracks · \(full) known duration\n\(known) measured, \(pending) pending, \(unknown) unavailable. Some formats report estimated lengths."
    }
}
