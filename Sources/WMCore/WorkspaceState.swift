import CoreGraphics
import Foundation

/// Everything `WorkspaceState` knows about one window, apart from its order in the row.
public struct Placement: Codable, Equatable {
    public var workspace: Int
    public var isFloating: Bool
    public var isFocused: Bool
    public var isFullscreen: Bool
    // Only for tiled windows, and missing from files saved before windows could be stacked.
    /// Windows with the same column ID are stacked.
    public var column: UUID?
    public var columnWidth: CGFloat?
    public var height: CGFloat?
}

/// Which workspace each display shows, for saving.
public struct DisplayState: Codable, Equatable {
    public var shown: [String: Int]
    public var homes: [Int: String]
    public var focused: String
}

/// Which windows belong to which workspace, in what order, and which one had focus.
/// Every window is in exactly one workspace, either tiled in its row or floating.
/// Every display shows exactly one workspace, and no workspace is on two displays.
public struct WorkspaceState<Window: Hashable> {
    private var rows: [Int: TilingRow<Window>] = [:]
    private var floating: [Window: Int] = [:]
    private var focused: [Int: Window] = [:]
    private var fullscreen: [Int: Window] = [:]
    /// Every window that has had focus, most recent last.
    private var recent: [Window] = []

    /// Connected displays, main one first. Starts with a stand-in until `setDisplays`.
    public private(set) var displays = [Self.noDisplay]
    public private(set) var focusedDisplay = Self.noDisplay
    private var shown = [Self.noDisplay: 1]
    /// The display each workspace belongs to, even while that display is unplugged.
    private var homes: [Int: String] = [1: Self.noDisplay]
    /// What unplugged displays were showing, and what a stand-in display showed before.
    private var remembered: [String: Int] = [:]

    private static var noDisplay: String { "?" }

    public init() {}

    // MARK: - Looking things up

    /// The workspace shown on the focused display.
    public var active: Int { shown[focusedDisplay]! }

    public var allWindows: [Window] {
        rows.keys.sorted().flatMap { rows[$0]!.windows } + floating.keys
    }

    /// The workspaces that have any windows, in order.
    public var occupied: [Int] {
        (1...9).filter(hasWindows)
    }

    /// The window that last had focus in the active workspace.
    public var activeFocus: Window? { focused[active] }

    /// The tiled windows of a workspace, left to right and then top to bottom.
    public func row(_ workspace: Int) -> [Window] { rows[workspace]?.windows ?? [] }

    /// The window filling a workspace, if any. The others there should be hidden.
    public func fullscreenWindow(in workspace: Int) -> Window? { fullscreen[workspace] }

    public func workspace(of window: Window) -> Int? {
        floating[window] ?? rows.first { $0.value.windows.contains(window) }?.key
    }

    public func isFloating(_ window: Window) -> Bool { floating[window] != nil }

    public func workspace(on display: String) -> Int? { shown[display] }

    /// The display a workspace is on right now, or nil if it's hidden.
    public func display(showing workspace: Int) -> String? {
        shown.first { $0.value == workspace }?.key
    }

    private func hasWindows(_ workspace: Int) -> Bool {
        !row(workspace).isEmpty || floating.values.contains(workspace)
    }

    // MARK: - Displays

    /// Call when displays are connected or disconnected. Up to nine are supported.
    /// The active workspace stays on screen, moving to the main display if its own is gone.
    public mutating func setDisplays(_ ids: [String]) {
        let ids = Array(ids.prefix(9))
        guard !ids.isEmpty, ids != displays else { return }
        let lastActive = active
        for id in displays where !ids.contains(id) { remembered[id] = shown.removeValue(forKey: id) }

        // A returning display takes back its workspace from the one that was standing in.
        for id in ids where shown[id] == nil {
            if let workspace = remembered[id], homes[workspace] == id, let standIn = display(showing: workspace) {
                shown[standIn] = nil
            }
        }
        for id in ids where shown[id] == nil {
            let free = (1...9).filter { display(showing: $0) == nil }
            // In order: what it showed before, its own windows, an empty workspace, anything.
            let choice = remembered[id].flatMap { free.contains($0) ? $0 : nil }
                ?? free.first { hasWindows($0) && homes[$0] == id }
                ?? free.first { !hasWindows($0) }
                ?? free[0]
            shown[id] = choice
            if !hasWindows(choice) || homes[choice] == nil { homes[choice] = id }
            remembered[id] = nil
        }
        if display(showing: lastActive) == nil {
            remembered[ids[0]] = shown[ids[0]]
            shown[ids[0]] = lastActive
        }
        // The stand-in from before the first call was never a real display.
        for (workspace, home) in homes where home == Self.noDisplay { homes[workspace] = ids[0] }
        remembered[Self.noDisplay] = nil
        focusedDisplay = display(showing: lastActive)!
        displays = ids
    }

    public mutating func focusDisplay(_ id: String) {
        guard shown[id] != nil else { return }
        focusedDisplay = id
    }

    /// Goes to a workspace: on the display already showing it, else on the one it belongs to.
    public mutating func activate(_ number: Int) {
        if let display = display(showing: number) {
            focusedDisplay = display
            return
        }
        let home = hasWindows(number) ? homes[number] : nil
        if let home, displays.contains(home) { focusedDisplay = home }
        shown[focusedDisplay] = number
        remembered[focusedDisplay] = nil
        // If its own display is unplugged, it's only visiting this one.
        if home == nil { homes[number] = focusedDisplay }
    }

    public var displayState: DisplayState {
        DisplayState(shown: shown, homes: homes, focused: focusedDisplay)
    }

    /// Call before `setDisplays`, which then adjusts it to the displays connected now.
    public mutating func restoreDisplays(_ saved: DisplayState) {
        let numbers = Array(saved.shown.values) + saved.homes.keys
        guard saved.shown[saved.focused] != nil, Set(saved.shown.values).count == saved.shown.count,
              numbers.allSatisfy((1...9).contains)
        else { return }
        shown = saved.shown
        homes = saved.homes
        focusedDisplay = saved.focused
        displays = saved.shown.keys.sorted()
    }

    // MARK: - Windows

    /// Tiles a new window just right of the focused one, in the active workspace by default.
    public mutating func add(_ window: Window, to workspace: Int? = nil) {
        guard self.workspace(of: window) == nil else { return }
        let home = workspace ?? active
        rows[home, default: TilingRow()].insert(window, after: focused[home])
    }

    public mutating func remove(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        floating[window] = nil
        recent.removeAll { $0 == window }
        rows[home]?.remove(window)
        if focused[home] == window { focused[home] = nil }
        if fullscreen[home] == window { fullscreen[home] = nil }
    }

    /// Focusing a different window ends fullscreen, since that window would be hidden.
    public mutating func noteFocus(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        markFocused(window, in: home)
        if fullscreen[home] != window { fullscreen[home] = nil }
        if let display = display(showing: home) { focusedDisplay = display }
    }

    private mutating func markFocused(_ window: Window, in home: Int) {
        focused[home] = window
        rows[home]?.noteFocus(window)
        recent.removeAll { $0 == window }
        recent.append(window)
    }

    public mutating func toggleFullscreen(_ window: Window) {
        guard let home = workspace(of: window) else { return }
        let wasFullscreen = fullscreen[home] == window
        noteFocus(window)
        fullscreen[home] = wasFullscreen ? nil : window
    }

    public mutating func send(_ window: Window, to number: Int) {
        guard let home = workspace(of: window), home != number else { return }
        if !hasWindows(number), display(showing: number) == nil { homes[number] = focusedDisplay }
        let wasFloating = isFloating(window)
        let recentBefore = recent
        remove(window)
        recent = recentBefore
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
        let column = rows[home]?.column(of: window)
        return Placement(
            workspace: home, isFloating: isFloating(window),
            isFocused: focused[home] == window, isFullscreen: fullscreen[home] == window,
            column: column?.id, columnWidth: column?.width,
            height: column?.tiles.first { $0.window == window }?.height
        )
    }

    /// Puts a window back where it was. Restoring a row's windows in order keeps that order.
    public mutating func restore(_ window: Window, to placement: Placement) {
        remove(window)
        let home = placement.workspace
        if placement.isFloating {
            floating[window] = home
        } else {
            rows[home, default: TilingRow()].restore(
                window, column: placement.column ?? UUID(), width: placement.columnWidth ?? 1,
                height: placement.height ?? 1
            )
        }
        if placement.isFocused { markFocused(window, in: home) }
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
        guard let home = workspace(of: window) else { return nil }
        return rows[home]?.neighbor(of: window, toward: direction, among: visible)
    }

    /// The window to focus when switching between floating and tiled windows in the active
    /// workspace: the last one used of the other kind, or nil if there is none.
    public func otherKind(from window: Window?, among visible: Set<Window>) -> Window? {
        // Focus can also be on something we don't manage, such as a dialog.
        let current = window.flatMap { workspace(of: $0) == active ? $0 : nil } ?? activeFocus
        let wantsFloating = !(current.map(isFloating) ?? false)
        let candidates = allWindows.filter {
            workspace(of: $0) == active && isFloating($0) == wantsFloating && visible.contains($0)
        }
        return recent.last(where: candidates.contains) ?? candidates.first
    }

    /// The window to focus when arriving in a workspace from another display.
    public func entry(
        into workspace: Int, movingToward direction: Direction, among visible: Set<Window>
    ) -> Window? {
        rows[workspace]?.entry(movingToward: direction, among: visible)
    }

    /// Returns false if the window has nowhere to go within its workspace.
    @discardableResult
    public mutating func move(_ window: Window, toward direction: Direction, among visible: Set<Window>) -> Bool {
        guard let home = workspace(of: window) else { return false }
        return rows[home]?.move(window, toward: direction, among: visible) ?? false
    }

    public mutating func toggleStacked(_ window: Window, among visible: Set<Window>) {
        guard let home = workspace(of: window) else { return }
        rows[home]?.toggleStacked(window, among: visible)
    }

    public mutating func resize(
        _ window: Window, _ change: Resize, in area: CGRect, among visible: Set<Window>,
        minSizes: [Window: CGSize] = [:], gap: CGFloat = 0
    ) {
        guard let home = workspace(of: window) else { return }
        rows[home]?.resize(window, change, in: area, among: visible, minSizes: minSizes, gap: gap)
    }

    /// Undoes all resizing in a workspace.
    public mutating func balance(_ workspace: Int) {
        rows[workspace]?.balance()
    }

    /// Where the tiled windows of a workspace go when it's shown in `area`.
    public func frames(
        of workspace: Int, in area: CGRect, among visible: Set<Window>,
        minSizes: [Window: CGSize] = [:], gap: CGFloat = 0
    ) -> [(window: Window, frame: CGRect)] {
        rows[workspace]?.frames(in: area, among: visible, minSizes: minSizes, gap: gap) ?? []
    }

    /// Moves a tiled window to another display's workspace, entering from the side it came
    /// from, and keeps it focused.
    public mutating func move(_ window: Window, toward direction: Direction, ontoDisplay display: String) {
        guard let target = shown[display], let home = workspace(of: window), home != target,
              !isFloating(window)
        else { return }
        remove(window)
        switch direction {
        case .right: rows[target, default: TilingRow()].insertFirst(window)
        case .left: rows[target, default: TilingRow()].insert(window, after: nil)
        case .up, .down: rows[target, default: TilingRow()].insert(window, after: focused[target])
        }
        noteFocus(window)
    }
}
