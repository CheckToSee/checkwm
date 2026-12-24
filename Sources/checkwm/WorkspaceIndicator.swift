import AppKit

struct WorkspaceSummary: Equatable {
    var active: Int
    /// The workspaces on screen, one per display, including the active one.
    var shown: [Int]
    var occupied: [Int]
}

/// Draws the menu bar icon: one numbered box per workspace in use. The active one is filled,
/// and those showing on other displays are lightly shaded.
func workspaceIndicator(_ summary: WorkspaceSummary) -> NSImage {
    let numbers = Set(summary.occupied + summary.shown).sorted()
    let box = NSSize(width: 36, height: 18)
    let spacing: CGFloat = 4
    let width = CGFloat(numbers.count) * (box.width + spacing) - spacing

    let image = NSImage(size: NSSize(width: width, height: box.height), flipped: false) { _ in
        for (index, number) in numbers.enumerated() {
            let origin = NSPoint(x: CGFloat(index) * (box.width + spacing), y: 0)
            let rect = NSRect(origin: origin, size: box)
            if number != summary.active, summary.shown.contains(number) {
                NSColor.black.withAlphaComponent(0.3).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            }
            drawBox(number, in: rect, filled: number == summary.active)
        }
        return true
    }
    // A template image is recolored by macOS to suit a light or dark menu bar.
    image.isTemplate = true
    image.accessibilityDescription = "Workspace \(summary.active)"
    return image
}

private func drawBox(_ number: Int, in rect: NSRect, filled: Bool) {
    let lineWidth: CGFloat = 1.5
    // A line is drawn centered on its path, so move the path in to keep it inside the box.
    let inset = filled ? 0 : lineWidth / 2
    let path = NSBezierPath(
        roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: 4 - inset, yRadius: 4 - inset
    )
    path.lineWidth = lineWidth
    NSColor.black.set()
    if filled { path.fill() } else { path.stroke() }

    let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    let text = NSAttributedString(
        string: "\(number)", attributes: [.font: font, .foregroundColor: NSColor.black]
    )
    // Center by the height of the digits, not the line, which has extra space below.
    let origin = NSPoint(
        x: rect.midX - text.size().width / 2,
        y: rect.midY - font.capHeight / 2 + font.descender
    )
    NSGraphicsContext.saveGraphicsState()
    // In a filled box, cut the digit out so the menu bar shows through.
    if filled { NSGraphicsContext.current?.compositingOperation = .destinationOut }
    text.draw(at: origin)
    NSGraphicsContext.restoreGraphicsState()
}
