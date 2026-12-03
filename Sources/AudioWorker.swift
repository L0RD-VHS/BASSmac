import Foundation

struct AudioSnapshot {
    var state: Int = 0
    var position = 0.0
    var duration = -1.0
    var endSync = false
    var cachedBytes: UInt64 = 0
}
struct AudioOpenResult {
    let snapshot: AudioSnapshot?
    let error: String?
    var effectsOK = true
}

/// The UI owns only snapshots. All operations on the current BASS channel,
/// including seeking, opening, querying, changing DSP and freeing it, are
/// serialized here. Slow file I/O cannot monopolize the main event loop.
final class AudioWorker {
    private let queue = DispatchQueue(label: "BASSmac.playback", qos: .userInitiated)
    private let lock = NSLock()
    private var requested: UInt32 = 0
    private var active: UInt32 = 0
    private var converted: URL?
    private var knownDuration = -1.0
    var device: UInt32 = 0 // assigned once before submitting operations
    private func request(_ token: UInt32) { lock.lock(); requested = token; lock.unlock() }
    private func wanted(_ token: UInt32) -> Bool { lock.lock(); defer { lock.unlock() }; return requested == token }
    private func clean() { knownDuration = -1; np_close(); if let url = converted { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); converted = nil } }
    private func snapshot() -> AudioSnapshot {
        if knownDuration <= 0 { knownDuration = np_duration() }
        return AudioSnapshot(state: Int(np_state()), position: np_position(), duration: knownDuration, endSync: np_has_end_sync(), cachedBytes: np_cached_bytes())
    }
    private func apply(_ p: EffectsPreferences, volume: Double) -> Bool {
        let result = p.gains.withUnsafeBufferPointer { np_effects(p.eqEnabled, $0.baseAddress, p.pan, p.chorus, p.echo, p.echoDelay, p.echoFeedback, p.flanger, p.distortion, p.reverb, p.reverbTime) }
        _ = np_set_volume(p.volume(volume)); return result
    }
    static func findFFmpeg(_ configured: String) -> String? {
        let choices = configured.isEmpty ? ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"] : [configured]
        return choices.first { MachO.executableHasARM64($0) }
    }
    // WMA has no native BASS add-on for macOS; FST content can exceed BASS's
    // module support. Decode on demand to PCM in a temporary CAF, retaining
    // the original playlist URL. No shell is invoked.
    private func convertFallback(_ url: URL, tool: String, token: UInt32) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BASSmac-decoder-\(UUID().uuidString)", isDirectory: true)
        let dest = folder.appendingPathComponent("decoded.caf")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["-nostdin", "-v", "error"] + (url.pathExtension.lowercased() == "fst" ? ["-f", "libopenmpt"] : []) + ["-i", url.path, "-map", "0:a:0", "-vn", "-c:a", "pcm_f32le", "-f", "caf", dest.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run()
            while p.isRunning && wanted(token) { Thread.sleep(forTimeInterval: 0.1) }
            if p.isRunning { p.terminate() }
            p.waitUntilExit()
            if p.terminationStatus == 0 && wanted(token) { return dest }
        } catch { NSLog("Fallback decoder: %@", String(describing: error)) }
        try? FileManager.default.removeItem(at: folder); return nil
    }
    func open(_ url: URL, token: UInt32, volume: Double, effects: EffectsPreferences, preferences: AdvancedPreferences, resume: Double = 0, completion: @escaping (AudioOpenResult) -> Void) {
        request(token)
        queue.async { [self] in
            guard wanted(token) else { return }
            _ = np_select_device(device)
            clean(); active = token
            let source = url.isFileURL ? url.path : url.absoluteString
            let remoteMount = url.isFileURL && (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == false
            // File-user caching is used only for mounted remote files; ordinary
            // local files use the standard BASS file decoder directly.
            let cache = remoteMount ? preferences.networkDiskCacheMB : 0
            var ok = source.withCString { np_open($0, token, Int32(cache), Int32(preferences.networkCacheRateMB)) }
            var detail = "BASS error \(np_error())"
            if !ok, url.isFileURL, ["wma", "fst"].contains(url.pathExtension.lowercased()) {
                let format = url.pathExtension.uppercased()
                if let tool = Self.findFFmpeg(preferences.ffmpegPath) {
                    if let file = convertFallback(url, tool: tool, token: token) {
                        converted = file
                        ok = file.path.withCString { np_open($0, token, 0, 0) }
                        detail = "\(format) conversion or playback failed (BASS error \(np_error()))."
                    } else { detail = "FFmpeg could not decode this \(format) file. FST fallback requires libopenmpt." }
                } else { detail = "\(format) fallback needs an ARM64 FFmpeg executable (with libopenmpt for FST). Set its path under Settings → Add-ons." }
            }
            guard wanted(token) else { clean(); return }
            var result: AudioOpenResult
            if ok {
                let fxOK = apply(effects, volume: volume)
                // Restore before starting audio, so the start of the track is
                // never briefly audible. The decoder determines seekability.
                if resume > 0 {
                    let offset = PlaybackResume.offset(resume, duration: np_duration())
                    if offset == 0 || !np_seek(offset) {
                        NSLog("BASSmac: saved position unavailable; playing from the beginning.")
                        _ = np_seek(0)
                    }
                }
                if np_play() { result = AudioOpenResult(snapshot: snapshot(), error: nil, effectsOK: fxOK) }
                else { let code = np_error(); clean(); result = AudioOpenResult(snapshot: nil, error: "BASS playback error \(code)") }
            } else { clean(); result = AudioOpenResult(snapshot: nil, error: detail) }
            let reply = result
            DispatchQueue.main.async { completion(reply) }
        }
    }
    func close(token: UInt32) {
        request(token)
        queue.async { [self] in guard wanted(token) else { return }; _ = np_select_device(device); clean(); active = token }
    }
    func inspect(token: UInt32, completion: @escaping (AudioSnapshot) -> Void) {
        queue.async { [self] in guard wanted(token), active == token else { return }; _ = np_select_device(device); let s = snapshot(); DispatchQueue.main.async { completion(s) } }
    }
    func seek(_ seconds: Double, token: UInt32, completion: @escaping (Bool, AudioSnapshot) -> Void) {
        queue.async { [self] in guard wanted(token), active == token else { return }; _ = np_select_device(device); let ok = np_seek(seconds); let s = snapshot(); DispatchQueue.main.async { completion(ok,s) } }
    }
    func setPaused(_ paused: Bool, token: UInt32, completion: @escaping (AudioSnapshot) -> Void) {
        queue.async { [self] in guard wanted(token), active == token else { return }; _ = np_select_device(device); if paused { _ = np_pause() } else { _ = np_play() }; let s = snapshot(); DispatchQueue.main.async { completion(s) } }
    }
    func setVolume(_ value: Float, token: UInt32) {
        queue.async { [self] in guard wanted(token), active == token else { return }; _ = np_select_device(device); _ = np_set_volume(value) }
    }
    func setEffects(_ p: EffectsPreferences, volume: Double, token: UInt32, completion: @escaping (Bool) -> Void) {
        queue.async { [self] in guard wanted(token), active == token else { return }; _ = np_select_device(device); let ok = apply(p, volume: volume); DispatchQueue.main.async { completion(ok) } }
    }
    func diagnostics(completion: @escaping (String) -> Void) {
        queue.async { [self] in
            _ = np_select_device(device)
            let cpu = np_cpu(), rate = np_output_rate(), period = np_device_period(), latency = np_device_latency()
            let str = cpu < 0 ? "BASS is not initialized." : String(format: "Output: %d Hz · min. buffer: %d ms · latency: %d ms\nBASS load: %.2f%% · disk cache: %.1f MiB", rate,period,latency,Double(cpu),Double(np_cached_bytes())/1048576)
            DispatchQueue.main.async { completion(str) }
        }
    }
    func shutdown(token: UInt32, checkpointToken: UInt32?, metadata: OperationQueue,
                  checkpoint: @escaping (AudioSnapshot) -> Void, completion: @escaping () -> Void) {
        request(token)
        queue.async { [self] in
            _ = np_select_device(device)
            if let previous = checkpointToken, active == previous {
                let last = snapshot()
                DispatchQueue.main.async { checkpoint(last) }
            }
            clean(); metadata.waitUntilAllOperationsAreFinished(); np_shutdown()
            DispatchQueue.main.async { completion() }
        }
    }
}
