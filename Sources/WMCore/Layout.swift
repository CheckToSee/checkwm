import CoreGraphics

public enum Direction: String {
    case left, down, up, right
}

/// The half of `area` on the given side, in Accessibility coordinates (y grows downwards).
/// Opposite halves always meet exactly; any odd pixel goes to the right or bottom one.
public func half(of area: CGRect, toward direction: Direction) -> CGRect {
    let leftWidth = (area.width / 2).rounded(.down)
    let topHeight = (area.height / 2).rounded(.down)
    switch direction {
    case .left:
        return CGRect(x: area.minX, y: area.minY, width: leftWidth, height: area.height)
    case .right:
        return CGRect(
            x: area.minX + leftWidth, y: area.minY,
            width: area.width - leftWidth, height: area.height
        )
    case .up:
        return CGRect(x: area.minX, y: area.minY, width: area.width, height: topHeight)
    case .down:
        return CGRect(
            x: area.minX, y: area.minY + topHeight,
            width: area.width, height: area.height - topHeight
        )
    }
}

/// Converts between AppKit coordinates (origin at the bottom-left of the primary
/// display, y up) and Accessibility coordinates (origin top-left, y down).
/// The same formula works in both directions.
public func flipVertically(_ rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
    CGRect(
        x: rect.minX, y: primaryDisplayHeight - rect.maxY,
        width: rect.width, height: rect.height
    )
}
