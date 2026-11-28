import Foundation
import MediaPlayer

// Use public macOS media APIs. The OS chooses whether/where to display its
// Now Playing Control Strip item, including while another application is active.
final class SystemNowPlaying {
    enum Action { case play, pause, toggle, stop, previous, next, seek(Double) }
    private let center = MPNowPlayingInfoCenter.default()
    private let commands = MPRemoteCommandCenter.shared()
    private var targets: [(MPRemoteCommand, Any)] = []
    private var last: State?
    private var lastPublishedAt = 0.0
    private let handler: (Action) -> Bool
    struct State: Equatable {
        var token: UInt32
        var title: String
        var artist: String
        var position: Double
        var duration: Double
        var rate: Double
        var paused: Bool
        var count: Int
        var index: Int
    }
    init(handler: @escaping (Action) -> Bool) {
        self.handler = handler
        func bind(_ command: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> Action?) {
            let target = command.addTarget { [weak self] event in
                guard let self = self, let action = action(event) else { return .commandFailed }
                // Only marshal the nonblocking command submission onto the UI
                // thread. The existing serial audio worker performs the I/O.
                if Thread.isMainThread { return self.handler(action) ? .success : .commandFailed }
                // Avoid a synchronous cross-thread wait while publishing state
                // to MediaPlayer; stale commands are checked again on the UI thread.
                DispatchQueue.main.async { [weak self] in _ = self?.handler(action) }
                return .success
            }
            targets.append((command, target)); command.isEnabled = false
        }
        bind(commands.playCommand) { _ in .play }
        bind(commands.pauseCommand) { _ in .pause }
        bind(commands.togglePlayPauseCommand) { _ in .toggle }
        bind(commands.stopCommand) { _ in .stop }
        bind(commands.previousTrackCommand) { _ in .previous }
        bind(commands.nextTrackCommand) { _ in .next }
        bind(commands.changePlaybackPositionCommand) { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent, e.positionTime.isFinite else { return nil }
            return .seek(e.positionTime)
        }
    }
    private func enable(_ command: MPRemoteCommand, _ value: Bool) {
        if command.isEnabled != value { command.isEnabled = value }
    }
    func update(_ state: State?, playable: Bool, previous: Bool, next: Bool, seekable: Bool, force: Bool = false) {
        enable(commands.playCommand, playable)
        enable(commands.pauseCommand, state != nil && state?.paused == false)
        enable(commands.togglePlayPauseCommand, playable)
        enable(commands.stopCommand, state != nil)
        enable(commands.previousTrackCommand, previous)
        enable(commands.nextTrackCommand, next)
        enable(commands.changePlaybackPositionCommand, seekable)
        guard let state = state else {
            if last != nil { center.playbackState = .stopped; center.nowPlayingInfo = nil }
            last = nil; return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !force, let old = last, old.token == state.token, old.title == state.title, old.artist == state.artist,
           old.duration == state.duration, old.rate == state.rate, old.paused == state.paused,
           old.count == state.count, old.index == state.index,
           abs(state.position - (old.position + (now - lastPublishedAt) * old.rate)) < 2 { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: state.title,
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, state.position),
                                   MPNowPlayingInfoPropertyPlaybackRate: state.rate,
                                   MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
                                   MPNowPlayingInfoPropertyPlaybackQueueCount: state.count,
                                   MPNowPlayingInfoPropertyPlaybackQueueIndex: state.index,
                                   MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue]
        if !state.artist.isEmpty { info[MPMediaItemPropertyArtist] = state.artist }
        if state.duration > 0 && state.duration.isFinite { info[MPMediaItemPropertyPlaybackDuration] = state.duration }
        center.nowPlayingInfo = info
        center.playbackState = state.paused ? .paused : .playing
        last = state; lastPublishedAt = now
    }
    func shutdown() {
        for (command, target) in targets { command.removeTarget(target); command.isEnabled = false }
        targets.removeAll(); center.playbackState = .stopped; center.nowPlayingInfo = nil; last = nil
    }
}
