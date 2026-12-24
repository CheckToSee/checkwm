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

// MARK: - Splitting

/// No window is planned narrower or shorter than this, even if its app would allow it.
public let smallestTile: CGFloat = 100

/// Splits `area` into columns, left to right. See `split`.
public func columns(minWidths: [CGFloat], weights: [CGFloat]? = nil, in area: CGRect) -> [CGRect] {
    split(area.width, minimums: minWidths, weights: weights).map {
        CGRect(x: area.minX + $0.start, y: area.minY, width: $0.length, height: area.height)
    }
}

/// Splits `area` into rows, top to bottom. See `split`.
public func rows(minHeights: [CGFloat], weights: [CGFloat]? = nil, in area: CGRect) -> [CGRect] {
    split(area.height, minimums: minHeights, weights: weights).map {
        CGRect(x: area.minX, y: area.minY + $0.start, width: area.width, height: $0.length)
    }
}

/// Divides `total` into one part per entry of `minimums` (0 means no known minimum).
/// Parts are in proportion to `weights` (equal if nil) unless one needs more than its share;
/// the rest then split what's left.
/// If the minimums can't all fit, parts overlap evenly but stay inside `total`.
private func split(
    _ total: CGFloat, minimums: [CGFloat], weights: [CGFloat]?
) -> [(start: CGFloat, length: CGFloat)] {
    guard !minimums.isEmpty else { return [] }
    let needed = usableMinimums(minimums, total)
    let sum = needed.reduce(0, +)

    if sum > total {
        guard needed.count > 1 else { return [(0, total)] }
        let squeeze = (total - needed.last!) / (sum - needed.last!)
        var offset: CGFloat = 0
        return needed.map { length in
            defer { offset += length }
            return (min((offset * squeeze).rounded(.down), total - length), length)
        }
    }

    // Rounding the edges, not the lengths, stops errors from adding up along the way.
    let lengths = shares(of: total, weights: weights ?? needed.map { _ in 1 }, minimums: needed)
    var position: CGFloat = 0
    var start: CGFloat = 0
    return lengths.indices.map { index in
        position += lengths[index]
        let isLast = index == lengths.count - 1
        let end = isLast ? total : (position + 0.001).rounded(.down)
        defer { start = end }
        return (start, end - start)
    }
}

private func usableMinimums(_ minimums: [CGFloat], _ total: CGFloat) -> [CGFloat] {
    minimums.map { min(max($0, smallestTile), total) }
}

/// Divides `total` in proportion to `weights`, except that no part is below its minimum.
/// The minimums must fit.
private func shares(of total: CGFloat, weights: [CGFloat], minimums: [CGFloat]) -> [CGFloat] {
    // Give parts that need it their minimum, then recompute the shares of the others.
    // Smaller shares can push another part below its minimum, so repeat until none is.
    var fixed = [CGFloat?](repeating: nil, count: weights.count)
    while true {
        let free = weights.indices.filter { fixed[$0] == nil }
        let left = total - fixed.compactMap { $0 }.reduce(0, +)
        let unit = left / max(free.map { weights[$0] }.reduce(0, +), .leastNormalMagnitude)
        guard let index = free.first(where: { minimums[$0] > weights[$0] * unit }) else {
            return weights.indices.map { fixed[$0] ?? weights[$0] * unit }
        }
        fixed[index] = minimums[index]
    }
}

/// New weights after growing one part by `fraction` of `total` (negative shrinks it), as far
/// as the minimums allow. Starts from the sizes on screen, so a part held at its minimum
/// responds to the first step in the other direction.
func resized(
    _ weights: [CGFloat], minimums: [CGFloat], index: Int, by fraction: CGFloat, total: CGFloat
) -> [CGFloat] {
    let needed = usableMinimums(minimums, total)
    guard weights.count > 1, total > 0, needed.reduce(0, +) <= total else { return weights }
    let current = shares(of: total, weights: weights, minimums: needed)

    var otherWeights = current
    var otherMinimums = needed
    otherWeights.remove(at: index)
    otherMinimums.remove(at: index)
    let largest = total - otherMinimums.reduce(0, +)
    let length = min(max(current[index] + fraction * total, needed[index]), largest)
    var lengths = shares(of: total - length, weights: otherWeights, minimums: otherMinimums)
    lengths.insert(length, at: index)

    // Keep the sum, so sizes stay in proportion to those of windows that aren't visible.
    let sum = weights.reduce(0, +)
    return lengths.map { $0 / total * sum }
}
