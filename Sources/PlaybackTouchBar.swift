import AppKit

/// A full-height custom position slider. Decorative grooves are just a visual
/// treatment, not an audio waveform. Keep native NSSlider accessibility.
final class TouchBarScrubber: NSSlider {
    private(set) var tracking = false
    override var intrinsicContentSize: NSSize { NSSize(width: 480, height: 30) }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        guard w > 4, h > 4 else { return }
        NSColor(white: 0.21, alpha: 1).setFill(); NSBezierPath(rect: bounds).fill()
        let track = NSRect(x: 2, y: 3, width: w - 4, height: h - 6)
        NSColor(white: 0.055, alpha: 1).setFill(); NSBezierPath(rect: track).fill()
        let grooves = NSBezierPath()
        var x = track.minX + 1
        while x < track.maxX {
            grooves.move(to: NSPoint(x: x, y: track.minY + 1))
            grooves.line(to: NSPoint(x: x, y: track.maxY - 1)); x += 2
        }
        NSColor(white: 0.25, alpha: 1).setStroke(); grooves.lineWidth = 0.65; grooves.stroke()
        let marker = CGFloat(ControlPosition.scrubberX(doubleValue, width: Double(w)))
        NSColor(white: isEnabled ? 0.96 : 0.35, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: marker - 1.75, y: 0, width: 3.5, height: h), xRadius: 1.5, yRadius: 1.5).fill()
    }
    private func preview(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        doubleValue = ControlPosition.scrubberFraction(Double(point.x - bounds.minX), width: Double(bounds.width))
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }; tracking = true; preview(event)
    }
    override func mouseDragged(with event: NSEvent) { if tracking { preview(event) } }
    override func mouseUp(with event: NSEvent) {
        guard tracking else { return }; preview(event); tracking = false; sendAction(action, to: target)
    }
    override func keyDown(with event: NSEvent) { super.keyDown(with: event); needsDisplay = true }
    func update(fraction: Double, enabled: Bool) {
        if isEnabled != enabled { isEnabled = enabled; needsDisplay = true }
        let position = enabled ? ControlPosition.clamp(fraction) : 0
        if !tracking && abs(doubleValue - position) >= 0.0001 { doubleValue = position; needsDisplay = true }
    }
}

// A single contiguous group prevents the OS from centering an independent
// slider and leaving a gap between it and the app icon. AppKit still manages
// the outer available Touch Bar space; the global Now Playing panel is separate.
final class PlaybackTouchBar: NSObject {
    private static let groupID = NSTouchBarItem.Identifier("local.nativemoduleplayer.touch.playerStrip.v2")
    let bar = NSTouchBar()
    private let scrubber = TouchBarScrubber(frame: NSRect(x: 0, y: 0, width: 480, height: 30))
    private let previousButton = NSButton(title: "Previous", target: nil, action: nil)
    private let playButton = NSButton(title: "Play", target: nil, action: nil)
    private let nextButton = NSButton(title: "Next", target: nil, action: nil)
    private let onShow: () -> Void
    private let onPrevious: () -> Void
    private let onPlay: () -> Void
    private let onNext: () -> Void
    private let onSeek: (Double) -> Void
    private var lastPlaying: Bool?

    init(onShow: @escaping () -> Void, onPrevious: @escaping () -> Void, onPlay: @escaping () -> Void,
         onNext: @escaping () -> Void, onSeek: @escaping (Double) -> Void) {
        self.onShow = onShow; self.onPrevious = onPrevious; self.onPlay = onPlay
        self.onNext = onNext; self.onSeek = onSeek
        super.init()
        let appButton = NSButton(title: "BASSmac", target: self, action: #selector(showPlayer))
        let source: NSImage? = NSApp.applicationIconImage
        let icon = source?.copy() as? NSImage
        icon?.size = NSSize(width: 24, height: 24); icon?.isTemplate = false
        appButton.image = icon; appButton.imagePosition = icon == nil ? .noImage : .imageOnly
        appButton.setAccessibilityLabel("Show BASSmac")
        func configure(_ button: NSButton, _ name: String, _ symbol: String, _ action: Selector) {
            button.target = self; button.action = action; button.setButtonType(.momentaryPushIn)
            setImage(button, symbol: symbol, description: name)
        }
        configure(previousButton, "Previous track", "backward.fill", #selector(previousTrack))
        configure(playButton, "Play", "play.fill", #selector(togglePlayback))
        configure(nextButton, "Next track", "forward.fill", #selector(nextTrack))
        scrubber.minValue = 0; scrubber.maxValue = 1; scrubber.doubleValue = 0
        scrubber.isContinuous = false; scrubber.target = self; scrubber.action = #selector(seekChanged(_:))
        scrubber.setAccessibilityLabel("Playback position")
        let buttons = [appButton, previousButton, playButton, nextButton]
        let stack = NSStackView(views: [appButton, scrubber, previousButton, playButton, nextButton])
        stack.orientation = .horizontal; stack.alignment = .centerY; stack.distribution = .fill; stack.spacing = 0
        for button in buttons {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            button.widthAnchor.constraint(equalToConstant: 62).isActive = true
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        scrubber.heightAnchor.constraint(equalToConstant: 30).isActive = true
        scrubber.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        scrubber.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrubber.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let item = NSCustomTouchBarItem(identifier: Self.groupID)
        item.view = stack; item.customizationLabel = "Playback controls"
        bar.templateItems = [item]; bar.defaultItemIdentifiers = [Self.groupID]
        bar.principalItemIdentifier = Self.groupID
        update(playing: false, playable: false, seekable: false, previous: false, next: false, fraction: 0)
    }
    private func setImage(_ button: NSButton, symbol: String, description: String) {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
        image?.isTemplate = true
        button.title = description; button.image = image; button.imagePosition = image == nil ? .noImage : .imageOnly
        button.setAccessibilityLabel(description)
    }
    @objc private func showPlayer() { onShow() }
    @objc private func previousTrack() { onPrevious() }
    @objc private func togglePlayback() { onPlay() }
    @objc private func nextTrack() { onNext() }
    @objc private func seekChanged(_ sender: NSSlider) { onSeek(sender.doubleValue) }
    func update(playing: Bool, playable: Bool, seekable: Bool, previous: Bool, next: Bool, fraction: Double) {
        if lastPlaying != playing {
            setImage(playButton, symbol: playing ? "pause.fill" : "play.fill", description: playing ? "Pause" : "Play")
            lastPlaying = playing
        }
        if playButton.isEnabled != playable { playButton.isEnabled = playable }
        if previousButton.isEnabled != previous { previousButton.isEnabled = previous }
        if nextButton.isEnabled != next { nextButton.isEnabled = next }
        scrubber.update(fraction: fraction, enabled: seekable)
    }
}
