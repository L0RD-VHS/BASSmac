import Foundation

// Decorative playback indicator, intentionally unrelated to audio samples.
struct VisualizerPattern {
    enum Mode: Equatable { case flat, still, animated }
    static let count = 10
    static let flatScale = 1.0 / 6.0
    static let peaks: [Double] = [0.42, 0.61, 0.79, 0.93, 0.70, 0.98, 0.81, 0.57, 0.72, 0.43]
    static func mode(state: Int, visible: Bool, reduceMotion: Bool) -> Mode {
        guard state == 1, visible else { return .flat }
        return reduceMotion ? .still : .animated
    }
    static func duration(_ index: Int) -> Double { 2.8 + Double((index * 7) % count) * 0.19 }
    static func frames(_ index: Int) -> [Double] {
        let peak = peaks[index]
        return [flatScale, peak * 0.65, peak, max(flatScale, peak * 0.35), peak * 0.81, flatScale]
    }
}

// BASS_ACTIVE_PAUSED (3) and BASS_ACTIVE_PAUSED_DEVICE (4) are paused.
// A 600 ms on/off cadence is intentionally distinct from the slow bars.
struct PlaybackIndicator {
    enum Mode: Equatable { case neutral, accent, blink }
    static let halfPeriod: TimeInterval = 0.6
    static func isPaused(_ state: Int) -> Bool { state == 3 || state == 4 }
    static func mode(state: Int, visible: Bool, reduceMotion: Bool) -> Mode {
        if state == 1 || state == 2 { return .accent }
        guard isPaused(state), visible else { return .neutral }
        return reduceMotion ? .accent : .blink
    }
}
