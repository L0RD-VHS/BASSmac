import Foundation

// New preferences have their own key, preserving the original audio settings.
struct AdvancedPreferences: Codable, Equatable {
    var fileReadAheadMB = 8
    var asynchronousFiles = true
    var networkDiskCacheMB = 256
    var networkCacheRateMB = 4
    var internetBufferMS = 5000
    var internetPrebufferPercent = 75
    var internetTimeoutMS = 15000
    var deviceUID = ""
    var outputRate = 0
    var stereo = false
    var soundFont = ""
    var midiVoices = 100
    var ffmpegPath = ""
    var disabledAddons: [String] = []
    static let key = "advancedAudioV06"
    var valid: Bool {
        [1,2,4,8,16,32,64].contains(fileReadAheadMB) && [0,64,128,256,512,1024,2048].contains(networkDiskCacheMB) && [1,2,4,8,16].contains(networkCacheRateMB) && (1000...60000).contains(internetBufferMS) && (0...100).contains(internetPrebufferPercent) && (1000...120000).contains(internetTimeoutMS) && [0,44100,48000,88200,96000,176400,192000].contains(outputRate) && (16...512).contains(midiVoices)
    }
    static func load(_ defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let p = try? JSONDecoder().decode(Self.self, from: data), p.valid else { return Self() }; return p
    }
    func save(_ defaults: UserDefaults) { if valid, let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }
}
struct EffectsPreferences: Codable, Equatable {
    static let frequencies: [Int] = [60,120,250,500,1000,2000,4000,8000,16000]
    var eqEnabled = false
    var gains = Array(repeating: 0.0, count: frequencies.count)
    var preamp = 0.0
    var pan = 0.0
    var chorus = 0.0 // wet/dry mix, percent
    var echo = 0.0
    var echoDelay = 300.0
    var echoFeedback = 30.0
    var flanger = 0.0
    var distortion = 0.0 // edge, percent; 0 = bypass
    var reverb = -96.0 // dB; -96 = bypass
    var reverbTime = 1000.0
    static let key = "effectsV06"
    var valid: Bool {
        gains.count == Self.frequencies.count && gains.allSatisfy { (-15...15).contains($0) } && (-24...0).contains(preamp) && (-1...1).contains(pan) && [chorus,echo,flanger,distortion].allSatisfy { (0...100).contains($0) } && (1...2000).contains(echoDelay) && (0...95).contains(echoFeedback) && (-96...0).contains(reverb) && (1...3000).contains(reverbTime)
    }
    static func load(_ d: UserDefaults) -> Self { guard let data = d.data(forKey: key), let p = try? JSONDecoder().decode(Self.self, from: data), p.valid else { return Self() }; return p }
    func save(_ d: UserDefaults) { if valid, let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) } }
    func volume(_ slider: Double) -> Float { Float(slider * pow(10, preamp / 20)) }
}
