import AppKit
import WMCore

/// Connects window events and user commands to the layout logic and the real windows.
final class WindowManager {
    /// Called with the active workspace and those that have windows, when either changes.
    var onWorkspacesChange: ((_ active: Int, _ occupied: [Int]) -> Void)?
    private var reported: (active: Int, occupied: [Int]) = (0, [])

    private let tracker = WindowTracker()
    private var state = WorkspaceState<AXWindow>()

    /// Widths that apps refused to go below.
    private var minWidths: [AXWindow: CGFloat] = [:]
    /// Where parked windows were before being moved out of view.
    private var framesBeforeParking: [AXWindow: CGRect] = [:]

    /// Saved windows not found yet, for example because they're on another desktop.
    private var unclaimed: [SavedState.Window] = []
    private var hasStarted = false
    /// The app we asked for a new window, so we can focus it when it appears.
    private var awaitingWindowFrom: pid_t?
    private var pendingSave: DispatchWorkItem?

    private var isLayoutScheduled = false
    private var layoutCount = 0
    /// Until this time, focus landing in another workspace is macOS's doing, not the user's.
    private var ignoreFocusElsewhereUntil = Date.distantPast

    /// Call once Accessibility permission has been granted.
    func start() {
        tracker.onEvent = { [weak self] event, window in
            // App names only: window titles can be private and shouldn't go in the system log.
            NSLog("checkwm: %@ #%d %@%@", "\(event)", window.id, window.appName,
                  window.isVisible ? "" : " (not visible)")
            self?.handle(event, window.window)
        }
        tracker.onScreenContentsChange = { [weak self] in self?.scheduleLayout() }
        let saved = SavedState.load()
        if let saved {
            unclaimed = saved.windows
            state.activate(saved.active)
        }
        ignoreFocusElsewhere()
        tracker.start()
        claimSavedPlaces(for: state.allWindows)
        hasStarted = true
        if saved != nil {
            layOut()
            if let focused = AXWindow.focused(), let home = state.workspace(of: focused) {
                if home == state.active { state.noteFocus(focused) } else { focusActiveWorkspace() }
            }
        }

        // The usable area changes when a display, the Dock or the menu bar does.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleLayout() }
        // The user switched desktops, or entered or left native full screen.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleLayout() }
    }

    /// Puts parked windows back where they were, and saves the arrangement for next time.
    func prepareToQuit() {
        guard hasStarted else { return }  // Don't replace a good save with an empty one.
        for (window, frame) in framesBeforeParking { window.setFrame(frame) }
        save()
    }

    // MARK: - Saving

    private func save() {
        pendingSave?.cancel()
        let windows = state.allWindows.compactMap { window -> SavedState.Window? in
            guard let traits = window.traits, let placement = state.placement(of: window) else { return nil }
            return SavedState.Window(
                traits: traits, placement: placement, frameBeforeParking: framesBeforeParking[window]
            )
        }
        unclaimed.removeAll { !$0.isAppStillRunning }
        SavedState(active: state.active, windows: windows + unclaimed).save()
    }

    /// Saves once things have been quiet for a moment, in case checkwm crashes later.
    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// Moves windows that checkwm knew before it restarted back to their old places.
    private func claimSavedPlaces(for windows: [AXWindow]) {
        guard !unclaimed.isEmpty else { return }
        let candidates = windows.compactMap { window in window.traits.map { (window: window, traits: $0) } }
        // After startup, a window may simply be new, so only accept a certain match.
        let pairs = matchWindows(
            saved: unclaimed.map(\.traits), current: candidates.map(\.traits), exactOnly: hasStarted
        ).sorted { $0.saved < $1.saved }  // Saved order is row order.

        for pair in pairs {
            let window = candidates[pair.current].window
            state.restore(window, to: unclaimed[pair.saved].placement)
            framesBeforeParking[window] = unclaimed[pair.saved].frameBeforeParking
        }
        let claimed = Set(pairs.map(\.saved))
        unclaimed = unclaimed.indices.filter { !claimed.contains($0) }.map { unclaimed[$0] }
        NSLog("checkwm: put %d window(s) back, %d not found", pairs.count, unclaimed.count)
    }

    // MARK: - Commands

    func perform(_ command: Command, config: Config) {
        switch command {
        case .focus(let direction): focusNeighbor(toward: direction)
        case .move(let direction): moveFocusedWindow(to: direction)
        case .switchToWorkspace(let number): switchToWorkspace(number)
        case .sendToWorkspace(let number): sendFocusedWindow(toWorkspace: number)
        case .fullscreen: toggleFullscreen()
        case .float: toggleFloating()
        case .close: closeFocusedWindow()
        case .openTerminal: openWindow(of: AppLauncher.find(config.terminal))
        case .openBrowser: openWindow(of: AppLauncher.findBrowser(config.browser))
        case .openFiles: openWindow(of: AppLauncher.finder)
        }
    }

    /// Opens a new window in the current workspace, starting the app if needed.
    private func openWindow(of url: URL?) {
        guard let url else { return }  // Already reported when the config was loaded.
        guard let app = AppLauncher.runningApp(at: url) else {
            AppLauncher.launch(url)
            return
        }
        // Don't activate the app yet: that would focus one of its existing windows, which
        // could be in another workspace.
        let pid = app.processIdentifier
        awaitingWindowFrom = pid
        guard AppLauncher.requestNewWindow(in: app) else {
            NSLog("checkwm: %@ has no Cmd+N menu item", app.localizedName ?? "the app")
            awaitingWindowFrom = nil
            AppLauncher.launch(url)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.awaitingWindowFrom == pid { self?.awaitingWindowFrom = nil }
        }
    }

    /// Moves a tiled window along the row. Anything else snaps to half of the screen.
    func moveFocusedWindow(to direction: Direction) {
        guard let window = AXWindow.focused() else {
            NSLog("checkwm: no focused window (or no Accessibility permission)")
            return
        }
        guard window != state.activeFullscreen else { return }
        let isTiled = state.activeRow.contains(window)
        if isTiled, direction == .left || direction == .right {
            state.move(window, toward: direction, among: tracker.visibleWindows())
            layOut()  // Right away, so the cursor goes to the window's new position.
        } else if let area = usableArea() {
            place(window, at: half(of: area, toward: direction))
        }
        centerCursor(on: window)
    }

    func focusNeighbor(toward direction: Direction) {
        guard let window = AXWindow.focused() else { return }
        guard let next = state.neighbor(of: window, toward: direction, among: tracker.visibleWindows())
        else { return }
        if state.activeFullscreen != nil {
            // The neighbor is parked, so bring it back before moving the cursor to it.
            state.noteFocus(next)
            layOut()
        }
        focus(next)
    }

    /// Takes the focused window out of the row, or puts it back.
    func toggleFloating() {
        guard let window = AXWindow.focused() else { return }
        state.toggleFloating(window)
        scheduleLayout()
    }

    /// Fills the usable screen with the focused window and hides the rest of the workspace.
    func toggleFullscreen() {
        guard let window = AXWindow.focused(), state.workspace(of: window) == state.active else { return }
        if state.isFloating(window), state.activeFullscreen != window {
            // Tiled windows get their place from the row, but a floating one must be remembered.
            framesBeforeParking[window] = window.frame
        }
        state.toggleFullscreen(window)
        scheduleLayout()
    }

    func closeFocusedWindow() {
        AXWindow.focused()?.close()
    }

    func switchToWorkspace(_ number: Int) {
        guard number != state.active else { return }
        state.activate(number)
        ignoreFocusElsewhere()
        layOut()
        focusActiveWorkspace()
    }

    /// Sends the focused window away and stays on the current workspace, like i3.
    func sendFocusedWindow(toWorkspace number: Int) {
        guard number != state.active, let window = AXWindow.focused(),
              state.workspace(of: window) == state.active
        else { return }
        state.send(window, to: number)
        ignoreFocusElsewhere()
        layOut()
        focusActiveWorkspace()
    }

    func gatherAllWindows() {
        state.gatherAll()
        scheduleLayout()
    }

    // MARK: - Events

    private func handle(_ event: WindowTracker.Event, _ window: AXWindow) {
        switch event {
        case .focused:
            handleFocus(window)
            return  // Focus alone doesn't change the layout.
        case .opened:
            state.add(window)
            if hasStarted { claimSavedPlaces(for: [window]) }
            if let pid = awaitingWindowFrom, window.pid == pid {
                awaitingWindowFrom = nil
                layOut()
                focus(window)
            }
            // Some apps set their own size just after opening, so check again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.scheduleLayout()
            }
        case .closed:
            if window == state.activeFocus { passFocusOn(from: window) }
            state.remove(window)
            minWidths[window] = nil
            framesBeforeParking[window] = nil
            ignoreFocusElsewhere()
        case .minimized, .hidden:
            ignoreFocusElsewhere()  // The window keeps its place in the row for later.
        case .restored, .shown:
            break
        }
        scheduleLayout()
    }

    private func handleFocus(_ window: AXWindow) {
        if state.workspace(of: window) == state.active {
            let wasFullscreen = state.activeFullscreen != nil
            state.noteFocus(window)
            if wasFullscreen, state.activeFullscreen == nil { scheduleLayout() }
            return
        }
        // The user may have picked this window with Cmd-Tab, or macOS may have chosen it
        // because another one closed. Wait briefly, as the close can be reported second.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, AXWindow.focused() == window,
                  let home = self.state.workspace(of: window), home != self.state.active
            else { return }
            if Date() < self.ignoreFocusElsewhereUntil {
                self.focusActiveWorkspace()
            } else {
                self.state.noteFocus(window)
                self.switchToWorkspace(home)
            }
        }
    }

    /// Chooses the window to focus after `window` closes, unless macOS picks one itself.
    /// It doesn't when an app's last window closes: the app stays in front with no window.
    private func passFocusOn(from window: AXWindow) {
        let visible = tracker.visibleWindows()
        if let next = state.neighbor(of: window, toward: .left, among: visible)
            ?? state.neighbor(of: window, toward: .right, among: visible) {
            state.noteFocus(next)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if AXWindow.focused() == nil { self?.focusActiveWorkspace() }
        }
    }

    private func ignoreFocusElsewhere() {
        ignoreFocusElsewhereUntil = Date() + 0.5
    }

    /// Focuses a window and brings the cursor along. Only for focus changes made by
    /// checkwm: after a click, the cursor is already where the user wants it.
    private func focus(_ window: AXWindow) {
        window.focus()
        centerCursor(on: window)
    }

    private func centerCursor(on window: AXWindow) {
        guard let frame = window.frame else { return }
        CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
        // Without this, macOS ignores mouse movement for a moment after the jump.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private func focusActiveWorkspace() {
        let visible = tracker.visibleWindows()
        if let last = state.activeFocus, visible.contains(last) {
            focus(last)
        } else if let next = state.activeRow.first(where: visible.contains)
            ?? visible.first(where: { state.workspace(of: $0) == state.active }) {
            focus(next)
        } else {
            // Nothing here: take focus ourselves so typing doesn't reach a parked window.
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Layout

    /// Lays out once after the current burst of events, not once per event.
    private func scheduleLayout() {
        guard !isLayoutScheduled else { return }
        isLayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isLayoutScheduled = false
            self.layOut()
        }
    }

    private func layOut() {
        guard let area = usableArea() else { return }
        layoutCount += 1
        let visible = tracker.visibleWindows()
        reportWorkspaces()

        let fullscreen = state.activeFullscreen.flatMap { visible.contains($0) ? $0 : nil }
        if let fullscreen { place(fullscreen, at: area) }

        let tiled = fullscreen == nil ? state.activeRow.filter(visible.contains) : []
        let frames = columns(minWidths: tiled.map { minWidths[$0] ?? 0 }, in: area)
        for (window, frame) in zip(tiled, frames) {
            place(window, at: frame)
            framesBeforeParking[window] = nil
        }
        for window in visible where window != fullscreen {
            if fullscreen != nil || state.workspace(of: window) != state.active {
                park(window)
            } else if state.isFloating(window), let frame = framesBeforeParking.removeValue(forKey: window) {
                place(window, at: frame)
            }
        }
        learnMinWidths(from: Array(zip(tiled, frames)))
        scheduleSave()
    }

    private func reportWorkspaces() {
        let current = (active: state.active, occupied: state.occupied)
        guard current != reported else { return }
        reported = current
        onWorkspacesChange?(current.active, current.occupied)
    }

    /// Checks shortly after a layout for windows that refused to shrink, then makes room for them.
    private func learnMinWidths(from placed: [(AXWindow, CGRect)]) {
        let count = layoutCount
        // Some apps resize a moment late, so reading the width right away could mislead us.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.layoutCount == count else { return }  // A newer layout will check.
            var learned = false
            for (window, target) in placed {
                // Terminals round to whole character cells, so ignore less than about one cell.
                guard let width = window.frame?.width, width > target.width + 12,
                      width > self.minWidths[window] ?? 0
                else { continue }
                NSLog("checkwm: learned a minimum width of %.0f", width)
                self.minWidths[window] = width
                learned = true
            }
            if learned { self.layOut() }
        }
    }

    private func place(_ window: AXWindow, at target: CGRect) {
        guard let current = window.frame, !isClose(current, target) else { return }
        window.setFrame(target)
        if let actual = window.frame, !isClose(actual, target) {
            NSLog("checkwm: asked for %@, got %@", NSStringFromRect(target), NSStringFromRect(actual))
        }
    }

    /// Hides a window by moving it to the bottom-right corner, leaving about a point visible.
    /// macOS keeps the title bar above the Dock, so only the horizontal position is exact.
    /// macOS has no public way to hide a single window without minimizing it.
    private func park(_ window: AXWindow) {
        guard let display = NSScreen.screens.first?.frame, let frame = window.frame else { return }
        let corner = CGPoint(x: display.width - 1, y: display.height - 1)
        guard abs(frame.minX - corner.x) > 1 else { return }

        if framesBeforeParking[window] == nil { framesBeforeParking[window] = frame }
        window.setPosition(corner)
        if let actual = window.frame, abs(actual.minX - corner.x) > 1 {
            NSLog("checkwm: parked at %@ instead of %@",
                  NSStringFromPoint(actual.origin), NSStringFromPoint(corner))
        }
    }

    /// Apps often round their size by a point, which isn't worth correcting.
    private func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1
            && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    /// The primary display minus the menu bar and Dock, in Accessibility coordinates.
    private func usableArea() -> CGRect? {
        // screens[0] is the primary display. NSScreen.main is the one with keyboard focus.
        guard let primary = NSScreen.screens.first else { return nil }
        return flipVertically(primary.visibleFrame, primaryDisplayHeight: primary.frame.height)
    }
}
