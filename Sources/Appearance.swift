import AppKit

// No independent appearance preference: both normal selection and the
// playing-track highlight use dynamic macOS semantic colors.
final class AccentRowView: NSTableRowView {
    var current = false { didSet { if current != oldValue { needsDisplay = true } } }
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard current else { return }
        let rect = bounds.insetBy(dx: 2, dy: 1)
        guard rect.width > 0, rect.height > 0 else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {
        super.drawSelection(in: dirtyRect)
        if current && isSelected && selectionHighlightStyle != .none {
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2.5, dy: 1.5), xRadius: 4, yRadius: 4)
            path.lineWidth = 1; path.stroke()
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}
