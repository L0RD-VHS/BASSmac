import AppKit

/// Native slider semantics (including VoiceOver), with a compact rotary face.
/// Vertical/horizontal drag and wheel change the value, not the window position.
final class RotaryVolume: NSSlider {
    private var dragOrigin: NSPoint?
    private var dragValue = 0.0
    override var isFlipped: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let size = min(bounds.width, bounds.height)
        guard size > 4 else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let r = size / 2 - 3
        let sweep = CGFloat(ControlPosition.knobAngle(doubleValue))
        let accent = NSColor.controlAccentColor
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: r, startAngle: 225, endAngle: -45, clockwise: true)
        arc.lineWidth = max(2, size * 0.085); arc.lineCapStyle = .round
        NSColor.tertiaryLabelColor.withAlphaComponent(0.7).setStroke(); arc.stroke()
        if doubleValue > 0 {
            let level = NSBezierPath(); level.appendArc(withCenter: center, radius: r, startAngle: 225, endAngle: sweep, clockwise: true)
            level.lineWidth = arc.lineWidth; level.lineCapStyle = .round
            accent.setStroke(); level.stroke()
        }
        let faceRadius = r - arc.lineWidth - 1.5
        let face = NSBezierPath(ovalIn: NSRect(x: center.x-faceRadius, y: center.y-faceRadius, width: faceRadius*2, height: faceRadius*2))
        NSColor.controlBackgroundColor.setFill(); face.fill()
        NSGradient(starting: NSColor.controlColor, ending: NSColor.controlBackgroundColor)?.draw(in: face, angle: -90)
        NSColor.separatorColor.setStroke(); face.lineWidth = 0.8; face.stroke()
        let radians = sweep * .pi / 180
        let dx = cos(radians), dy = sin(radians)
        let mark = NSBezierPath()
        mark.move(to: NSPoint(x: center.x + dx * faceRadius * 0.45, y: center.y + dy * faceRadius * 0.45))
        mark.line(to: NSPoint(x: center.x + dx * faceRadius * 0.83, y: center.y + dy * faceRadius * 0.83))
        mark.lineWidth = max(2, size * 0.065); mark.lineCapStyle = .round
        accent.setStroke(); mark.stroke()
    }
    func updateValue(_ value: Double) {
        doubleValue = ControlPosition.clamp(value); needsDisplay = true
        toolTip = "Volume: \(Int((doubleValue * 100).rounded()))% · Drag or scroll"
    }
    private func change(_ value: Double) {
        let next = ControlPosition.clamp(value)
        guard next != doubleValue else { return }
        updateValue(next); sendAction(action, to: target)
    }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        dragOrigin = event.locationInWindow; dragValue = doubleValue
    }
    override func mouseDragged(with event: NSEvent) {
        guard isEnabled, let start = dragOrigin else { return }
        let p = event.locationInWindow
        change(ControlPosition.dragVolume(initial: dragValue, dx: Double(p.x - start.x), dy: Double(p.y - start.y)))
    }
    override func mouseUp(with event: NSEvent) { mouseDragged(with: event); dragOrigin = nil }
    override func scrollWheel(with event: NSEvent) {
        guard isEnabled else { return }
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        change(ControlPosition.wheelVolume(initial: doubleValue, delta: Double(delta), precise: event.hasPreciseScrollingDeltas))
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: change(doubleValue - 0.05)
        case 124, 126: change(doubleValue + 0.05)
        default: super.keyDown(with: event)
        }
        needsDisplay = true
    }
}
