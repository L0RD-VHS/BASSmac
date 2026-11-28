import Foundation

// Do not accidentally launch an Intel-only FFmpeg through Rosetta. Inspect
// the Mach-O architecture table (thin or FAT / FAT64, either byte order).
enum MachO {
    static func hasARM64(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 8 else { return false }
        func word(_ i: Int, little: Bool = false) -> UInt32 {
            let a = bytes[i..<(i+4)]
            return (little ? Array(a.reversed()) : Array(a)).reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let arm64: UInt32 = 0x0100000c, magic = word(0)
        if magic == 0xfeedfacf { return word(4) == arm64 }
        if magic == 0xcffaedfe { return word(4, little: true) == arm64 }
        let little = magic == 0xbebafeca || magic == 0xbfbafeca
        let wide = magic == 0xcafebabf || magic == 0xbfbafeca
        guard magic == 0xcafebabe || magic == 0xbebafeca || wide else { return false }
        let count = Int(word(4, little: little)), stride = wide ? 32 : 20
        guard count > 0, count <= (bytes.count - 8) / stride else { return false }
        return (0..<count).contains { word(8+$0*stride, little: little) == arm64 }
    }
    static func executableHasARM64(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path), let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096) else { return false }
        return hasARM64(Array(data))
    }
}
