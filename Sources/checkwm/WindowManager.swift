import AppKit
import WMCore

/// Connects window events and user commands to the layout logic and the real windows.
final class WindowManager {
    /// Called when the workspaces in the menu bar need updating.
    var onWorkspacesChange: ((WorkspaceSummary) -> Void)?
    private var reported: WorkspaceSummary?

    private let tracker = WindowTracker()
    private var state = WorkspaceState<AXWindow>()

    /// Sizes that apps refused to go below.
    private var minSizes: [AXWindow: CGSize] = [:]
    private var hasGaps = false
    private var outerGap: CGFloat = 0
    private var innerGap: CGFloat = 0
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
            if let displays = saved.displays { state.restoreDisplays(displays) } else { state.activate(saved.active) }
        }
        state.setDisplays(connectedDisplays().map(\.id))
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
        ) { [weak self] _ in
            // macOS moves windows and focus around by itself while displays change.
            self?.ignoreFocusElsewhere(for: 2)
            self?.scheduleLayout()
        }
        // The user switched desktops, or entered or left native full screen.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleLayout() }
    }

    /// Puts parked windows back where they were, and saves the arrangement for next time.
    func prepareToQuit() {
        guard hasStarted else { return }  // Don't replace a good save with an empty one.
        let displays = connectedDisplays()
        for (window, frame) in framesBeforeParking {
            // The display it was on may be gone.
            let isReachable = displays.contains { $0.area.contains(CGPoint(x: frame.midX, y: frame.midY)) }
            window.setFrame(isReachable ? frame : centered(frame.size, in: displays.first?.area ?? frame))
        }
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
        SavedState(
            active: state.active, displays: state.displayState, windows: windows + unclaimed
        ).save()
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

    /// Call when the config has been loaded, which can be before `start`.
    func use(_ config: Config) {
        hasGaps = config.gaps
        outerGap = CGFloat(config.outerGap)
        innerGap = CGFloat(config.innerGap)
        if hasStarted { scheduleLayout() }
    }

    func perform(_ command: Command, config: Config) {
        switch command {
        case .focus(let direction): focusNeighbor(toward: direction)
        case .focusFloating: focusOtherKind()
        case .move(let direction): moveFocusedWindow(to: direction)
        case .switchToWorkspace(let number): switchToWorkspace(number)
        case .sendToWorkspace(let number): sendFocusedWindow(toWorkspace: number)
        case .resize(let change): resizeFocusedWindow(change)
        case .balance: balanceSizes()
        case .toggleGaps: toggleGaps()
        case .stack: toggleStacked()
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

    /// Moves a tiled window along its row or stack, then on to the next display. Anything else
    /// snaps to half of its screen.
    func moveFocusedWindow(to direction: Direction) {
        guard let window = AXWindow.focused(), let frame = window.frame else {
            NSLog("checkwm: no focused window (or no Accessibility permission)")
            return
        }
        let displays = connectedDisplays()
        guard let display = display(for: frame, in: displays) else { return }
        let home = state.workspace(of: window)
        if let home, state.fullscreenWindow(in: home) == window { return }

        let isTiled = home != nil && !state.isFloating(window)
        let visible = tracker.visibleWindows()
        if isTiled, state.move(window, toward: direction, among: visible) {
            layOut()  // Right away, so the cursor goes to the window's new position.
        } else if isTiled, let next = neighbor(of: display, toward: direction, in: displays) {
            state.move(window, toward: direction, ontoDisplay: next.id)
            layOut()
        } else if !isTiled {
            place(window, at: half(of: display.area, toward: direction))
        }
        centerCursor(on: window)
    }

    /// The focused window and its workspace, if it's tiled, on screen and not fullscreen.
    private func focusedTile() -> (window: AXWindow, workspace: Int)? {
        guard let window = AXWindow.focused(), let home = state.workspace(of: window),
              !state.isFloating(window), state.display(showing: home) != nil,
              state.fullscreenWindow(in: home) == nil
        else { return nil }
        return (window, home)
    }

    /// Stacks the focused window below the ones on its left, or takes it out of its stack.
    func toggleStacked() {
        guard let (window, _) = focusedTile() else { return }
        state.toggleStacked(window, among: tracker.visibleWindows())
        layOut()
        centerCursor(on: window)
    }

    func resizeFocusedWindow(_ change: Resize) {
        guard let (window, home) = focusedTile(),
              let display = connectedDisplays().first(where: { $0.id == state.display(showing: home) })
        else { return }
        state.resize(
            window, change, in: tilingArea(of: display), among: tracker.visibleWindows(),
            minSizes: minSizes, gap: hasGaps ? innerGap : 0
        )
        layOut()
    }

    /// Makes the columns of the current workspace equally wide, and stacked windows equally tall.
    func balanceSizes() {
        state.balance(state.active)
        layOut()
    }

    func toggleGaps() {
        hasGaps.toggle()
        scheduleLayout()
    }

    /// Goes from the tiled windows to the last used floating one, or back.
    func focusOtherKind() {
        guard let next = state.otherKind(from: AXWindow.focused(), among: tracker.visibleWindows())
        else { return }
        let wasFullscreen = state.fullscreenWindow(in: state.active) != nil
        state.noteFocus(next)
        if wasFullscreen { layOut() }  // The other window is parked, so bring it back first.
        focus(next)
    }

    /// Focuses the next window in the row or stack, then goes on to the next display.
    func focusNeighbor(toward direction: Direction) {
        let visible = tracker.visibleWindows()
        if let window = AXWindow.focused(),
           let next = state.neighbor(of: window, toward: direction, among: visible) {
            let isFullscreen = state.workspace(of: window).flatMap(state.fullscreenWindow) != nil
            state.noteFocus(next)
            // The neighbor is parked, so bring it back before moving the cursor to it.
            if isFullscreen { layOut() }
            focus(next)
            return
        }

        let displays = connectedDisplays()
        guard let current = displays.first(where: { $0.id == state.focusedDisplay }),
              let next = neighbor(of: current, toward: direction, in: displays)
        else { return }
        state.focusDisplay(next.id)
        ignoreFocusElsewhere()
        // Enter from the near side, unless one window fills the display.
        if state.fullscreenWindow(in: state.active) == nil,
           let entry = state.entry(into: state.active, movingToward: direction, among: visible) {
            state.noteFocus(entry)
        }
        reportWorkspaces()
        focusActiveWorkspace()
    }

    /// Takes the focused window out of the row, or puts it back.
    func toggleFloating() {
        guard let window = AXWindow.focused() else { return }
        state.toggleFloating(window)
        scheduleLayout()
    }

    /// Fills the usable screen with the focused window and hides the rest of the workspace.
    func toggleFullscreen() {
        guard let window = AXWindow.focused(), let home = state.workspace(of: window),
              state.display(showing: home) != nil
        else { return }
        if state.isFloating(window), state.fullscreenWindow(in: home) != window {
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
        guard let window = AXWindow.focused(), let home = state.workspace(of: window), home != number,
              state.display(showing: home) != nil
        else { return }
        state.noteFocus(window)
        rememberFloatingFrames()
        state.send(window, to: number)
        ignoreFocusElsewhere()
        layOut()
        focusActiveWorkspace()
    }

    func gatherAllWindows() {
        rememberFloatingFrames()
        state.gatherAll()
        scheduleLayout()
    }

    // MARK: - Events

    /// The workspace shown on the display that a window is on.
    private func workspaceUnder(_ window: AXWindow) -> Int? {
        guard let frame = window.frame, let display = display(for: frame, in: connectedDisplays()) else { return nil }
        return state.workspace(on: display.id)
    }

    private func handle(_ event: WindowTracker.Event, _ window: AXWindow) {
        switch event {
        case .focused:
            handleFocus(window)
            return  // Focus alone doesn't change the layout.
        case .opened:
            // Windows found at startup stay on their display; new ones go where the user is.
            state.add(window, to: hasStarted ? nil : workspaceUnder(window))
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
            minSizes[window] = nil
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
            let fullscreen = state.fullscreenWindow(in: state.active)
            state.noteFocus(window)
            if fullscreen != nil, fullscreen != window { scheduleLayout() }
            return
        }
        // The user may have picked this window with Cmd-Tab, or macOS may have chosen it
        // because another one closed. Wait briefly, as the close can be reported second.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, AXWindow.focused() == window,
                  let home = self.state.workspace(of: window), home != self.state.active
            else { return }
            // The focus change can arrive before the news that a display was unplugged.
            let displaysChanged = self.connectedDisplays().map(\.id) != self.state.displays
            if displaysChanged || Date() < self.ignoreFocusElsewhereUntil {
                self.focusActiveWorkspace()
            } else {
                // If the window is showing on another display, this just moves there.
                self.state.noteFocus(window)
                self.switchToWorkspace(home)
                self.scheduleLayout()
            }
        }
    }

    /// Chooses the window to focus after `window` closes, unless macOS picks one itself.
    /// It doesn't when an app's last window closes: the app stays in front with no window.
    private func passFocusOn(from window: AXWindow) {
        let visible = tracker.visibleWindows()
        let next = [Direction.up, .down, .left, .right].lazy.compactMap { [state] in
            state.neighbor(of: window, toward: $0, among: visible)
        }.first
        if let next { state.noteFocus(next) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if AXWindow.focused() == nil { self?.focusActiveWorkspace() }
        }
    }

    private func ignoreFocusElsewhere(for seconds: TimeInterval = 0.5) {
        ignoreFocusElsewhereUntil = max(ignoreFocusElsewhereUntil, Date() + seconds)
    }

    /// Unplugging a display can hide the focused window, which would go on receiving typing.
    private func refocusIfHidden() {
        ignoreFocusElsewhere(for: 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let window = AXWindow.focused(),
                  let home = self.state.workspace(of: window), self.state.display(showing: home) == nil
            else { return }
            self.focusActiveWorkspace()
        }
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
        } else if let next = state.row(state.active).first(where: visible.contains)
            ?? visible.first(where: { state.workspace(of: $0) == state.active }) {
            focus(next)
        } else {
            // Nothing here: take focus ourselves so typing doesn't reach a parked window.
            NSApp.activate(ignoringOtherApps: true)
            moveCursorToFocusedDisplay()
        }
    }

    /// Shows the user which display is focused when there's no window on it to focus.
    private func moveCursorToFocusedDisplay() {
        guard let frame = connectedDisplays().first(where: { $0.id == state.focusedDisplay })?.frame,
              let cursor = CGEvent(source: nil)?.location, !frame.contains(cursor)
        else { return }
        CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
        CGAssociateMouseAndMouseCursorPosition(1)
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
        let displays = connectedDisplays()
        guard !displays.isEmpty else { return }  // Can happen briefly while displays change.
        if displays.map(\.id) != state.displays {
            rememberFloatingFrames()
            state.setDisplays(displays.map(\.id))
            refocusIfHidden()
        }
        layoutCount += 1
        let visible = tracker.visibleWindows()
        adoptDraggedWindows(visible, displays)
        reportWorkspaces()

        var toPark = visible
        var placed: [(AXWindow, CGRect)] = []
        for display in displays {
            guard let workspace = state.workspace(on: display.id) else { continue }
            if let window = state.fullscreenWindow(in: workspace), visible.contains(window) {
                place(window, at: display.area)
                placed.append((window, display.area))
                toPark.remove(window)
                continue
            }
            let tiles = state.frames(
                of: workspace, in: tilingArea(of: display), among: visible,
                minSizes: minSizes, gap: hasGaps ? innerGap : 0
            )
            for (window, frame) in tiles {
                place(window, at: frame)
                framesBeforeParking[window] = nil
                placed.append((window, frame))
                toPark.remove(window)
            }
            for window in toPark where state.isFloating(window) && state.workspace(of: window) == workspace {
                unparkFloating(window, on: display)
                toPark.remove(window)
            }
        }
        for window in toPark { park(window, displays) }
        checkSizes(of: placed)
        scheduleSave()
    }

    private func tilingArea(of display: Display) -> CGRect {
        hasGaps ? display.area.insetBy(dx: outerGap, dy: outerGap) : display.area
    }

    /// A floating window dragged to another display joins the workspace showing there.
    private func adoptDraggedWindows(_ visible: Set<AXWindow>, _ displays: [Display]) {
        guard displays.count > 1 else { return }
        for window in visible where state.isFloating(window) && framesBeforeParking[window] == nil {
            guard let home = state.workspace(of: window), state.display(showing: home) != nil,
                  let target = workspaceUnder(window), target != home
            else { continue }
            let hadFocus = window == state.activeFocus
            state.send(window, to: target)
            if hadFocus { state.noteFocus(window) }
        }
    }

    /// Call before changing which display floating windows belong on. The next layout then
    /// moves them there, instead of taking their old position for a drag by the user.
    private func rememberFloatingFrames() {
        for window in state.allWindows where state.isFloating(window) && framesBeforeParking[window] == nil {
            framesBeforeParking[window] = window.frame
        }
    }

    /// Puts a floating window back where it was, or in the middle if its workspace has since
    /// moved to a different display.
    private func unparkFloating(_ window: AXWindow, on display: Display) {
        if let frame = framesBeforeParking.removeValue(forKey: window) {
            let isHere = display.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
            place(window, at: isHere ? frame : centered(frame.size, in: display.area))
        } else if let frame = window.frame,
                  WMCore.display(for: frame, in: connectedDisplays())?.id != display.id {
            place(window, at: centered(frame.size, in: display.area))
        }
    }

    private func reportWorkspaces() {
        let current = WorkspaceSummary(
            active: state.active, shown: state.displays.compactMap(state.workspace(on:)),
            occupied: state.occupied
        )
        guard current != reported else { return }
        reported = current
        onWorkspacesChange?(current)
    }

    /// Checks shortly after a layout for windows that refused to shrink, then makes room for
    /// them. Also asks again if a window is still the wrong size: one that just changed display
    /// can limit itself to the size of the old one until it notices.
    private func checkSizes(of placed: [(AXWindow, CGRect)]) {
        let count = layoutCount
        // Some apps resize a moment late, so reading the size right away could mislead us.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.layoutCount == count else { return }  // A newer layout will check.
            var learned = false
            for (window, target) in placed {
                self.place(window, at: target)
                guard let actual = window.frame?.size else { continue }
                var known = self.minSizes[window] ?? .zero
                // Terminals round to whole character cells, so ignore less than about one cell.
                if actual.width > target.width + 12, actual.width > known.width {
                    NSLog("checkwm: learned a minimum width of %.0f", actual.width)
                    known.width = actual.width
                    learned = true
                }
                if actual.height > target.height + 30, actual.height > known.height {
                    NSLog("checkwm: learned a minimum height of %.0f", actual.height)
                    known.height = actual.height
                    learned = true
                }
                self.minSizes[window] = known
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

    /// Hides a window by moving it past a bottom corner, leaving about a point visible.
    /// macOS keeps the title bar above the Dock, so only the horizontal position is exact.
    /// macOS has no public way to hide a single window without minimizing it.
    private func park(_ window: AXWindow, _ displays: [Display]) {
        guard let frame = window.frame, let display = display(for: frame, in: displays) else { return }
        let spot = parkingSpot(for: frame.size, on: display, in: displays)
        func isParked(_ frame: CGRect) -> Bool {
            abs(frame.minX - spot.x) <= 1 && abs(frame.minY - spot.y) <= parkingSlack
        }
        guard !isParked(frame) else { return }

        if framesBeforeParking[window] == nil { framesBeforeParking[window] = frame }
        window.setPosition(spot)
        if let actual = window.frame, !isParked(actual) {
            NSLog("checkwm: parked at %@ instead of %@",
                  NSStringFromPoint(actual.origin), NSStringFromPoint(spot))
        }
    }

    /// Apps often round their size by a point, which isn't worth correcting.
    private func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1
            && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    /// The main display comes first.
    private func connectedDisplays() -> [Display] {
        // screens[0] is the main display. NSScreen.main is the one with keyboard focus.
        guard let height = NSScreen.screens.first?.frame.height else { return [] }
        return NSScreen.screens.map { screen in
            Display(
                id: screen.stableID,
                frame: flipVertically(screen.frame, primaryDisplayHeight: height),
                area: flipVertically(screen.visibleFrame, primaryDisplayHeight: height)
            )
        }
    }
}

private extension NSScreen {
    /// Display numbers can change when a display is plugged back in, but its UUID doesn't.
    var stableID: String {
        let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return "\(number)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
