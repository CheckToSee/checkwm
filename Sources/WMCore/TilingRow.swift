import CoreGraphics
import Foundation

/// A way to change the size of a tiled window.
public enum Resize: String {
    case wider, narrower, taller, shorter
}

/// A row of columns, left to right, each holding one or more windows stacked top to bottom.
/// Generic over the window type, so the rules can be checked with plain numbers instead of
/// real windows.
public struct TilingRow<Window: Hashable> {
    struct Tile {
        var window: Window
        /// Relative to the other windows in the column.
        var height: CGFloat = 1
    }

    struct Column {
        /// Lets windows find their column again after a restart.
        var id = UUID()
        /// Relative to the other columns in the row.
        var width: CGFloat = 1
        var tiles: [Tile]
        /// The window that last had focus, which is the one to return to.
        var recent: Window?

        func visibleTiles(_ visible: Set<Window>) -> [Tile] { tiles.filter { visible.contains($0.window) } }

        /// The window to focus when entering this column.
        func entry(_ visible: Set<Window>) -> Window? {
            if let recent, visible.contains(recent) { return recent }
            return visibleTiles(visible).first?.window
        }
    }

    /// Columns are never empty.
    private(set) var columns: [Column] = []

    public init() {}

    /// Every window, column by column from the left, each from top to bottom.
    public var windows: [Window] { columns.flatMap { $0.tiles.map(\.window) } }

    private func position(of window: Window) -> (column: Int, tile: Int)? {
        for (index, column) in columns.enumerated() {
            if let tile = column.tiles.firstIndex(where: { $0.window == window }) { return (index, tile) }
        }
        return nil
    }

    func column(of window: Window) -> Column? { position(of: window).map { columns[$0.column] } }

    // MARK: - Adding and removing

    /// New columns get an average width, so they fit in even after others were resized.
    private func newColumn(_ window: Window) -> Column {
        Column(width: average(columns.map(\.width)), tiles: [Tile(window: window)])
    }

    /// Adds `window` in a new column just right of `neighbor`'s, or at the end if `neighbor`
    /// isn't in the row.
    public mutating func insert(_ window: Window, after neighbor: Window?) {
        guard position(of: window) == nil else { return }
        let index = neighbor.flatMap { position(of: $0) }.map { $0.column + 1 }
        columns.insert(newColumn(window), at: index ?? columns.count)
    }

    public mutating func insertFirst(_ window: Window) {
        guard position(of: window) == nil else { return }
        columns.insert(newColumn(window), at: 0)
    }

    /// Adds a window at the bottom of the column with this ID, or as a new last column.
    mutating func restore(_ window: Window, column id: UUID, width: CGFloat, height: CGFloat) {
        guard position(of: window) == nil else { return }
        func usable(_ size: CGFloat) -> CGFloat { size.isFinite && size > 0 ? size : 1 }
        let tile = Tile(window: window, height: usable(height))
        if let index = columns.firstIndex(where: { $0.id == id }) {
            columns[index].tiles.append(tile)
        } else {
            columns.append(Column(id: id, width: usable(width), tiles: [tile]))
        }
    }

    public mutating func remove(_ window: Window) {
        guard let (column, tile) = position(of: window) else { return }
        columns[column].tiles.remove(at: tile)
        if columns[column].recent == window { columns[column].recent = nil }
        if columns[column].tiles.isEmpty { columns.remove(at: column) }
    }

    // MARK: - Getting around

    mutating func noteFocus(_ window: Window) {
        guard let column = position(of: window)?.column else { return }
        columns[column].recent = window
    }

    /// The nearest column on that side with a window in `visible`.
    private func neighborColumn(of index: Int, toward direction: Direction, among visible: Set<Window>) -> Int? {
        func isVisible(_ index: Int) -> Bool { !columns[index].visibleTiles(visible).isEmpty }
        switch direction {
        case .left: return columns.indices[..<index].last(where: isVisible)
        case .right: return columns.indices[(index + 1)...].first(where: isVisible)
        case .up, .down: return nil
        }
    }

    /// The nearest window in `visible` on that side, or nil if there is none. Going sideways
    /// leads to the window last used in that column.
    /// Minimized windows and those on another desktop are skipped.
    public func neighbor(
        of window: Window, toward direction: Direction, among visible: Set<Window>
    ) -> Window? {
        guard let (column, tile) = position(of: window) else { return nil }
        let stack = columns[column].tiles.map(\.window)
        switch direction {
        case .up: return stack[..<tile].last(where: visible.contains)
        case .down: return stack[(tile + 1)...].first(where: visible.contains)
        case .left, .right:
            return neighborColumn(of: column, toward: direction, among: visible)
                .flatMap { columns[$0].entry(visible) }
        }
    }

    /// The window to focus when arriving from another display, moving in `direction`.
    func entry(movingToward direction: Direction, among visible: Set<Window>) -> Window? {
        let entries = columns.compactMap { $0.entry(visible) }
        switch direction {
        case .right: return entries.first
        case .left: return entries.last
        case .up, .down: return nil
        }
    }

    // MARK: - Rearranging

    /// Moves `window` one step. Up and down swap it within its stack. Sideways, it first
    /// leaves its stack, and a column of its own swaps with the next one.
    /// Returns false if there's nowhere to go.
    @discardableResult
    public mutating func move(_ window: Window, toward direction: Direction, among visible: Set<Window>) -> Bool {
        guard let (column, tile) = position(of: window) else { return false }
        switch direction {
        case .up, .down:
            guard let other = neighbor(of: window, toward: direction, among: visible),
                  let target = position(of: other)
            else { return false }
            columns[column].tiles.swapAt(tile, target.tile)
        case .left, .right:
            if isStacked(window, among: visible) {
                leaveStack(window, toward: direction)
            } else if let target = neighborColumn(of: column, toward: direction, among: visible) {
                columns.swapAt(column, target)
            } else {
                return false
            }
        }
        return true
    }

    private func isStacked(_ window: Window, among visible: Set<Window>) -> Bool {
        column(of: window)?.visibleTiles(visible).contains { $0.window != window } ?? false
    }

    private mutating func leaveStack(_ window: Window, toward direction: Direction) {
        guard let column = position(of: window)?.column else { return }
        let new = newColumn(window)
        remove(window)
        columns.insert(new, at: direction == .left ? column : column + 1)
    }

    /// Puts `window` at the bottom of the column on its left, or if it's already stacked,
    /// in a column of its own again.
    public mutating func toggleStacked(_ window: Window, among visible: Set<Window>) {
        guard let column = position(of: window)?.column else { return }
        if isStacked(window, among: visible) {
            leaveStack(window, toward: .right)
        } else if let target = neighborColumn(of: column, toward: .left, among: visible) {
            // The target is further left, so removing this window doesn't change its index.
            remove(window)
            columns[target].tiles.append(Tile(window: window, height: average(columns[target].tiles.map(\.height))))
            columns[target].recent = window
        }
    }

    // MARK: - Sizes

    /// Where each visible window goes, with `gap` between them. `minSizes` holds the sizes that
    /// apps refused to go below.
    public func frames(
        in area: CGRect, among visible: Set<Window>, minSizes: [Window: CGSize] = [:], gap: CGFloat = 0
    ) -> [(window: Window, frame: CGRect)] {
        // Every tile carries a gap on its right and bottom. Widening the area by one gap puts
        // the last of them outside it.
        let area = widened(area, by: gap)
        let shown = columns.map { (width: $0.width, tiles: $0.visibleTiles(visible)) }.filter { !$0.tiles.isEmpty }
        let across = WMCore.columns(
            minWidths: shown.map { minWidth($0.tiles, minSizes) + gap }, weights: shown.map(\.width), in: area
        )
        return zip(shown, across).flatMap { column, frame in
            let down = rows(
                minHeights: column.tiles.map { minHeight($0, minSizes) + gap },
                weights: column.tiles.map(\.height), in: frame
            )
            return zip(column.tiles, down).map { ($0.window, widened($1, by: -gap)) }
        }
    }

    private func minWidth(_ tiles: [Tile], _ minSizes: [Window: CGSize]) -> CGFloat {
        max(tiles.map { minSizes[$0.window]?.width ?? 0 }.max() ?? 0, smallestTile)
    }

    private func minHeight(_ tile: Tile, _ minSizes: [Window: CGSize]) -> CGFloat {
        max(minSizes[tile.window]?.height ?? 0, smallestTile)
    }

    /// Changes the window's column width or its height in the stack by a twentieth of `area`,
    /// or by less if a window would get too small. The others share the difference.
    public mutating func resize(
        _ window: Window, _ change: Resize, in area: CGRect, among visible: Set<Window>,
        minSizes: [Window: CGSize] = [:], gap: CGFloat = 0
    ) {
        let area = widened(area, by: gap)  // As in `frames`.
        guard visible.contains(window), let (column, _) = position(of: window) else { return }
        switch change {
        case .wider, .narrower:
            let shown = columns.indices.filter { !columns[$0].visibleTiles(visible).isEmpty }
            let weights = resized(
                shown.map { columns[$0].width },
                minimums: shown.map { minWidth(columns[$0].visibleTiles(visible), minSizes) + gap },
                index: shown.firstIndex(of: column)!, by: change == .wider ? 0.05 : -0.05, total: area.width
            )
            for (index, weight) in zip(shown, weights) { columns[index].width = weight }
        case .taller, .shorter:
            let tiles = columns[column].tiles
            let shown = tiles.indices.filter { visible.contains(tiles[$0].window) }
            let weights = resized(
                shown.map { tiles[$0].height },
                minimums: shown.map { minHeight(tiles[$0], minSizes) + gap },
                index: shown.firstIndex { tiles[$0].window == window }!,
                by: change == .taller ? 0.05 : -0.05, total: area.height
            )
            for (index, weight) in zip(shown, weights) { columns[column].tiles[index].height = weight }
        }
    }

    /// Makes all columns equally wide, and the windows in each stack equally tall.
    public mutating func balance() {
        for column in columns.indices {
            columns[column].width = 1
            for tile in columns[column].tiles.indices { columns[column].tiles[tile].height = 1 }
        }
    }
}

private func widened(_ rect: CGRect, by gap: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: rect.minY, width: rect.width + gap, height: rect.height + gap)
}

private func average(_ weights: [CGFloat]) -> CGFloat {
    weights.isEmpty ? 1 : weights.reduce(0, +) / CGFloat(weights.count)
}
