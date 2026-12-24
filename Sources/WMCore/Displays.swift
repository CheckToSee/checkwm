import CoreGraphics

/// A connected display, in Accessibility coordinates (origin top-left of the main display).
public struct Display: Equatable {
    /// Stays the same when the display is unplugged and plugged back in.
    public var id: String
    public var frame: CGRect
    /// The frame minus the menu bar and Dock.
    public var area: CGRect

    public init(id: String, frame: CGRect, area: CGRect) {
        self.id = id
        self.frame = frame
        self.area = area
    }
}

/// The closest display on that side that is at least partly level with `display`.
public func neighbor(of display: Display, toward direction: Direction, in displays: [Display]) -> Display? {
    let from = display.frame
    func gap(to other: CGRect) -> CGFloat {
        switch direction {
        case .left: return from.minX - other.maxX
        case .right: return other.minX - from.maxX
        case .up: return from.minY - other.maxY
        case .down: return other.minY - from.maxY
        }
    }
    func isLevel(with other: CGRect) -> Bool {
        switch direction {
        case .left, .right: return other.minY < from.maxY && from.minY < other.maxY
        case .up, .down: return other.minX < from.maxX && from.minX < other.maxX
        }
    }
    return displays
        .filter { $0.id != display.id && gap(to: $0.frame) >= -1 && isLevel(with: $0.frame) }
        .min { gap(to: $0.frame) < gap(to: $1.frame) }
}

/// The display showing most of `frame`, or the nearest one if it's off every display.
public func display(for frame: CGRect, in displays: [Display]) -> Display? {
    func overlap(_ display: Display) -> CGFloat { overlapArea(display.frame, frame) }
    if let best = displays.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 { return best }
    func distance(_ display: Display) -> CGFloat {
        let dx = max(display.frame.minX - frame.midX, 0, frame.midX - display.frame.maxX)
        let dy = max(display.frame.minY - frame.midY, 0, frame.midY - display.frame.maxY)
        return dx * dx + dy * dy
    }
    return displays.min { distance($0) < distance($1) }
}

/// macOS moves a window up if its title bar would be too low, so parked windows can end up
/// this much higher than asked.
public let parkingSlack: CGFloat = 100

/// Where to put a window of this size so that only a sliver shows. Beside a bottom corner of
/// its own display if possible, but never spilling onto a neighboring display if avoidable.
public func parkingSpot(for size: CGSize, on display: Display, in displays: [Display]) -> CGPoint {
    let others = displays.filter { $0.id != display.id }
    let spots = ([display] + others).flatMap { display -> [CGPoint] in
        let y = display.frame.maxY - 1
        return [
            CGPoint(x: display.frame.maxX - 1, y: y),
            CGPoint(x: display.frame.minX - size.width + 1, y: y),
        ]
    }
    func visibleArea(_ spot: CGPoint) -> CGFloat {
        let highest = CGRect(
            x: spot.x, y: spot.y - parkingSlack, width: size.width, height: size.height + parkingSlack
        )
        return displays.map { overlapArea($0.frame, highest) }.reduce(0, +)
    }
    var best = spots[0]
    for spot in spots where visibleArea(spot) < visibleArea(best) - 1 { best = spot }
    return best
}

/// Centers a window in `area`, shrinking it if it's too big. For windows whose display changed.
public func centered(_ size: CGSize, in area: CGRect) -> CGRect {
    let width = min(size.width, area.width)
    let height = min(size.height, area.height)
    return CGRect(
        x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(),
        width: width, height: height
    )
}

private func overlapArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let overlap = a.intersection(b)
    return overlap.isNull ? 0 : overlap.width * overlap.height
}
