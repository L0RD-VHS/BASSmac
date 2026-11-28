import AppKit
import QuartzCore

/// A small, synthetic playback-state indicator. No audio taps, FFT, display link,
/// thread or recurring application timer. Core Animation interpolates ten layers.
final class TitlebarVisualizer: NSView {
    private var bars: [CALayer] = []
    private var mode: VisualizerPattern.Mode = .flat

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for i in 0..<VisualizerPattern.count {
            let bar = CALayer()
            bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: 12)
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.position = CGPoint(x: 6 + CGFloat(i) * 4.5, y: 4)
            bar.cornerRadius = 1.25
            bar.transform = CATransform3DMakeScale(1, CGFloat(VisualizerPattern.flatScale), 1)
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        setAccessibilityElement(false)
        toolTip = "Playback activity (decorative)"
        updateColors()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var mouseDownCanMoveWindow: Bool { true }
    override func layout() {
        super.layout()
        // AppKit sets the height of a right-edge accessory to match the chrome.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            bar.position = CGPoint(x: bounds.midX + (CGFloat(i) - 4.5) * 4.5,
                                   y: bounds.midY - 6)
        }
        CATransaction.commit()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); updateColors()
    }
    func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let color = mode == .flat ? NSColor.tertiaryLabelColor : NSColor.controlAccentColor
            for bar in bars { bar.backgroundColor = color.cgColor }
            CATransaction.commit()
        }
    }
    func setMode(_ next: VisualizerPattern.Mode) {
        guard mode != next else { return }
        mode = next
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            let scale = next == .still ? VisualizerPattern.peaks[i] : VisualizerPattern.flatScale
            bar.transform = CATransform3DMakeScale(1, CGFloat(scale), 1)
            if next == .animated {
                let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
                a.values = VisualizerPattern.frames(i).map { NSNumber(value: $0) }
                a.duration = VisualizerPattern.duration(i)
                a.repeatCount = .infinity
                a.calculationMode = .linear
                a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: VisualizerPattern.frames(i).count - 1)
                // Stagger the starting phases so the bars are not synchronized.
                a.timeOffset = a.duration * Double(i) / Double(VisualizerPattern.count)
                bar.add(a, forKey: "decorativePlayback")
            }
        }
        CATransaction.commit()
        updateColors()
    }
}
