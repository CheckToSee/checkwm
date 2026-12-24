/// Everything `WorkspaceState` knows about one window, apart from its order in the row.
public struct Placement: Codable, Equatable {
    public var workspace: Int
    public var isFloating: Bool
    public var isFocused: Bool
    public var isFullscreen: Bool
}

/// Which windows belong to which workspace, in what order, and which one had focus.
/// Every window is in exactly one workspace, either tiled in its row or floating.
public struct WorkspaceState<Window: Hashable> {
    public private(set) var active = 1
    private var rows: [Int: TilingRow<Window>] = [:]
    private var floating: [Window: Int] = [:]
    private var focused: [Int: Window] = [:]
    private var fullscreen: [Int: Window] = [:]

    public init() {}

    public var allWindows: [Window] {
        rows.keys.sorted().flatMap { rows[$0]!.windows } + floating.keys
    }

    /// The workspaces that have any windows, in order.
    public var occupied: [Int] {
        let tiled = rows.filter { !$0.value.windows.isEmpty }.map(\.key)
        return Set(tiled + floating.values).sorted()
    }

    /// The tiled windows of the active workspace, left to right.
    public var activeRow: [Window] { rows[active]?.windows ?? [] }

    /// The window that last had focus in the active workspace.
    public var activeFocus: Window? { focused[active] }

    /// The window filling the active workspace, if any. The others there should be hidden.
    public var activeFullscreen: Window? { fullscreen[active] }

    public func workspace(of window: Window) -> Int? {
        floating[window] ?? rows.first { $0.value.windows.contains(window) }?.key
    }

    public func isFloating(_ window: Window) -> Bool { floating[window] != nil }

    /// Tiles a new window in the active workspace, just right of the focused one.
    public mutating func add(_ window: Window) {
        guard workspace(of: window) == nil else { return }
        rows[active, default: TilingRow()].insert(window, after: activeFocus)
    }

    public mutating func remove(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        floating[window] = nil
        rows[home]?.remove(window)
        if focused[home] == window { focused[home] = nil }
        if fullscreen[home] == window { fullscreen[home] = nil }
    }

    public mutating func activate(_ number: Int) {
        active = number
    }

    /// Focusing a different window ends fullscreen, since that window would be hidden.
    public mutating func noteFocus(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        focused[home] = window
        if fullscreen[home] != window { fullscreen[home] = nil }
    }

    public mutating func toggleFullscreen(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        let wasFullscreen = fullscreen[home] == window
        noteFocus(window)
        fullscreen[home] = wasFullscreen ? nil : window
    }

    public mutating func send(_ window: Window, to number: Int) {
        guard let home = workspace(of: window), home != number else { return }
        let wasFloating = isFloating(window)
        remove(window)
        if wasFloating {
            floating[window] = number
        } else {
            rows[number, default: TilingRow()].insert(window, after: focused[number])
        }
    }

    public mutating func toggleFloating(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        if fullscreen[home] == window { fullscreen[home] = nil }
        if floating.removeValue(forKey: window) != nil {
            rows[home, default: TilingRow()].insert(window, after: nil)
        } else {
            rows[home]?.remove(window)
            floating[window] = home
        }
    }

    public func placement(of window: Window) -> Placement? {
        guard let home = workspace(of: window) else { return nil }
        return Placement(
            workspace: home, isFloating: isFloating(window),
            isFocused: focused[home] == window, isFullscreen: fullscreen[home] == window
        )
    }

    /// Puts a window back where it was. Restoring a row's windows in order keeps that order.
    public mutating func restore(_ window: Window, to placement: Placement) {
        remove(window)
        let home = placement.workspace
        if placement.isFloating {
            floating[window] = home
        } else {
            rows[home, default: TilingRow()].insert(window, after: nil)
        }
        if placement.isFocused { focused[home] = window }
        if placement.isFullscreen { fullscreen[home] = window }
    }

    /// Brings the windows of every workspace into the active one.
    public mutating func gatherAll() {
        fullscreen[active] = nil
        for window in allWindows { send(window, to: active) }
    }

    public func neighbor(
        of window: Window, toward direction: Direction, among visible: Set<Window>
    ) -> Window? {
        rows[active]?.neighbor(of: window, toward: direction, among: visible)
    }

    public mutating func move(_ window: Window, toward direction: Direction, among visible: Set<Window>) {
        rows[active]?.move(window, toward: direction, among: visible)
    }
}
