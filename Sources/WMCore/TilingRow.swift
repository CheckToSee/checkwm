import CoreGraphics

/// An ordered row of windows, left to right. Generic over the window type, so the
/// ordering rules can be checked with plain numbers instead of real windows.
public struct TilingRow<Window: Hashable> {
    public private(set) var windows: [Window] = []

    public init() {}

    /// Adds `window` just right of `neighbor`, or at the end if `neighbor` isn't in the row.
    public mutating func insert(_ window: Window, after neighbor: Window?) {
        guard !windows.contains(window) else { return }
        if let neighbor, let index = windows.firstIndex(of: neighbor) {
            windows.insert(window, at: index + 1)
        } else {
            windows.append(window)
        }
    }

    public mutating func insertFirst(_ window: Window) {
        guard !windows.contains(window) else { return }
        windows.insert(window, at: 0)
    }

    public mutating func remove(_ window: Window) {
        windows.removeAll { $0 == window }
    }

    /// The nearest window in `visible` on that side, or nil if there is none.
    /// Minimized windows and those on another desktop are skipped. Up and down have no neighbors.
    public func neighbor(
        of window: Window, toward direction: Direction, among visible: Set<Window>
    ) -> Window? {
        guard let index = windows.firstIndex(of: window) else { return nil }
        switch direction {
        case .left: return windows[..<index].last { visible.contains($0) }
        case .right: return windows[(index + 1)...].first { visible.contains($0) }
        case .up, .down: return nil
        }
    }

    /// Swaps `window` with its nearest visible neighbor. Does nothing at the end of the row.
    public mutating func move(_ window: Window, toward direction: Direction, among visible: Set<Window>) {
        guard let other = neighbor(of: window, toward: direction, among: visible),
              let from = windows.firstIndex(of: window),
              let to = windows.firstIndex(of: other)
        else { return }
        windows.swapAt(from, to)
    }
}

/// No column is planned narrower than this, even if its app would allow it.
public let narrowestColumn: CGFloat = 100

/// Splits `area` into one column per entry of `minWidths` (0 means no known minimum).
/// Columns are equal unless one needs more than its share; the rest then split what's left.
/// If the minimums can't all fit, columns overlap evenly but stay inside `area`.
public func columns(minWidths: [CGFloat], in area: CGRect) -> [CGRect] {
    guard !minWidths.isEmpty else { return [] }
    let needed = minWidths.map { min(max($0, narrowestColumn), area.width) }
    let total = needed.reduce(0, +)

    func column(x: CGFloat, width: CGFloat) -> CGRect {
        CGRect(x: x, y: area.minY, width: width, height: area.height)
    }

    if total > area.width {
        guard needed.count > 1 else { return [area] }
        let squeeze = (area.width - needed.last!) / (total - needed.last!)
        var offset: CGFloat = 0
        return needed.map { width in
            let x = min(area.minX + (offset * squeeze).rounded(.down), area.maxX - width)
            offset += width
            return column(x: x, width: width)
        }
    }

    // Give wide windows their minimum, then recompute the equal share for the others.
    // A smaller share can push another window over its limit, so repeat until none is.
    var widths = [CGFloat?](repeating: nil, count: needed.count)
    var share = area.width / CGFloat(needed.count)
    while let index = needed.indices.first(where: { widths[$0] == nil && needed[$0] > share }) {
        widths[index] = needed[index]
        let used = widths.compactMap { $0 }
        share = (area.width - used.reduce(0, +)) / CGFloat(max(needed.count - used.count, 1))
    }

    // Rounding the edges, not the widths, stops errors from adding up across the row.
    var position: CGFloat = 0
    var left = area.minX
    return needed.indices.map { index in
        position += widths[index] ?? share
        let isLast = index == needed.count - 1
        let right = isLast ? area.maxX : area.minX + (position + 0.001).rounded(.down)
        defer { left = right }
        return column(x: left, width: right - left)
    }
}
