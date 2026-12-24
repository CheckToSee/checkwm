import AppKit
import ApplicationServices

/// Watches every regular app and reports when its windows open, close, hide, minimize or gain focus.
/// Keep one instance alive for the whole life of the app.
final class WindowTracker {
    enum Event {
        case opened, closed, minimized, restored, hidden, shown, focused
    }

    struct TrackedWindow {
        let id: Int  // Our own number, for readable logs.
        let window: AXWindow
        let pid: pid_t
        let appName: String
        var isMinimized: Bool
        var isAppHidden: Bool

        var isVisible: Bool { !isMinimized && !isAppHidden }
    }

    var onEvent: ((Event, TrackedWindow) -> Void)?

    /// Called when windows appear on or vanish from the current desktop for any reason.
    /// macOS sends no notification when a window is moved to another desktop.
    var onScreenContentsChange: (() -> Void)?

    private var onScreenNumbers: Set<Int> = []
    private var windows: [AXWindow: TrackedWindow] = [:]
    private var observers: [pid_t: AXObserver] = [:]
    private var lastFocused: AXWindow?
    private var nextID = 1

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.didLaunchApplicationNotification) { $0.track($1) }
        observe(center, NSWorkspace.didTerminateApplicationNotification) { $0.untrack($1) }
        observe(center, NSWorkspace.didHideApplicationNotification) {
            $0.setAppHidden(true, pid: $1.processIdentifier)
        }
        observe(center, NSWorkspace.didUnhideApplicationNotification) {
            $0.setAppHidden(false, pid: $1.processIdentifier)
        }
        observe(center, NSWorkspace.didActivateApplicationNotification) { tracker, app in
            tracker.track(app)  // Does nothing if already tracked.
            tracker.scanWindows(of: app.processIdentifier)
            // Report focus even if it's the same window: the user chose it again.
            tracker.lastFocused = nil
            tracker.focusChanged(in: app.processIdentifier)
        }

        NSWorkspace.shared.runningApplications.forEach { track($0) }
        if let front = NSWorkspace.shared.frontmostApplication {
            focusChanged(in: front.processIdentifier)
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.checkScreenContents()
        }
    }

    /// The tracked windows the user could see right now: on this desktop, not minimized,
    /// not hidden, and not in native full screen. Also picks up any it didn't know about.
    func visibleWindows() -> Set<AXWindow> {
        var visible: Set<AXWindow> = []
        for pid in observers.keys {
            let present = AXWindow.all(in: pid)
            present?.forEach { add($0) }
            for tracked in windows.values where tracked.pid == pid && tracked.isVisible {
                // If the app didn't answer, assume nothing changed.
                let isHere = present?.contains(tracked.window) ?? true
                if isHere && !tracked.window.isFullScreen { visible.insert(tracked.window) }
            }
        }
        return visible
    }

    /// One cheap call to the window server, so it's fine to repeat every second.
    private func checkScreenContents() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let numbers = list
            .filter { $0[kCGWindowLayer as String] as? Int == 0 }  // Layer 0 is normal windows.
            .compactMap { $0[kCGWindowNumber as String] as? Int }
        guard Set(numbers) != onScreenNumbers else { return }
        onScreenNumbers = Set(numbers)
        onScreenContentsChange?()
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        action: @escaping (WindowTracker, NSRunningApplication) -> Void
    ) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let self, let app else { return }
            action(self, app)
        }
    }

    // MARK: - Apps

    private func track(_ app: NSRunningApplication, attemptsLeft: Int = 5) {
        let pid = app.processIdentifier
        // .regular means the app has a Dock icon; this skips background helpers.
        guard app.activationPolicy == .regular, !app.isTerminated, observers[pid] == nil else { return }

        if let observer = makeObserver(for: pid) {
            observers[pid] = observer
            scanWindows(of: pid)
        } else if attemptsLeft > 1 {
            // A launching app often isn't ready to answer Accessibility calls yet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.track(app, attemptsLeft: attemptsLeft - 1)
            }
        } else {
            NSLog("checkwm: could not observe %@", app.localizedName ?? "pid \(pid)")
        }
    }

    private func untrack(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        observers[pid] = nil
        windows.values.filter { $0.pid == pid }.forEach { remove($0.window) }
    }

    private func makeObserver(for pid: pid_t) -> AXObserver? {
        var created: AXObserver?
        let status = AXObserverCreate(pid, { _, element, name, context in
            guard let context else { return }
            let tracker = Unmanaged<WindowTracker>.fromOpaque(context).takeUnretainedValue()
            tracker.handle(name as String, element)
        }, &created)
        guard status == .success, let observer = created else { return nil }

        let appElement = AXUIElementCreateApplication(pid)
        let names = [
            kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
            kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
        ]
        for name in names where !subscribe(observer, to: name, on: appElement) {
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        return observer
    }

    private func subscribe(_ observer: AXObserver, to name: String, on element: AXUIElement) -> Bool {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = AXObserverAddNotification(observer, element, name as CFString, context)
        return status == .success || status == .notificationAlreadyRegistered
    }

    // MARK: - Windows

    private func handle(_ name: String, _ element: AXUIElement) {
        let window = AXWindow(element: element)
        switch name {
        case kAXWindowCreatedNotification:
            add(window)
        case kAXUIElementDestroyedNotification:
            remove(window)
        case kAXWindowMiniaturizedNotification:
            setMinimized(true, window)
        case kAXWindowDeminiaturizedNotification:
            add(window)
            setMinimized(false, window)
        case kAXFocusedWindowChangedNotification:
            if let pid = window.pid { focusChanged(in: pid) }
        default:
            break
        }
    }

    private func scanWindows(of pid: pid_t) {
        guard observers[pid] != nil else { return }
        AXWindow.all(in: pid)?.forEach { add($0) }
    }

    private func add(_ window: AXWindow) {
        guard windows[window] == nil, let pid = window.pid, let observer = observers[pid],
              window.isTileable,
              // Without this we'd never learn that the window closed, so don't track it.
              subscribe(observer, to: kAXUIElementDestroyedNotification, on: window.element)
        else { return }

        let app = NSRunningApplication(processIdentifier: pid)
        let tracked = TrackedWindow(
            id: nextID, window: window, pid: pid, appName: app?.localizedName ?? "pid \(pid)",
            isMinimized: window.isMinimized, isAppHidden: app?.isHidden ?? false
        )
        nextID += 1
        windows[window] = tracked
        onEvent?(.opened, tracked)
    }

    private func remove(_ window: AXWindow) {
        guard let tracked = windows.removeValue(forKey: window) else { return }
        if lastFocused == window { lastFocused = nil }
        onEvent?(.closed, tracked)
    }

    private func setMinimized(_ minimized: Bool, _ window: AXWindow) {
        guard var tracked = windows[window], tracked.isMinimized != minimized else { return }
        tracked.isMinimized = minimized
        windows[window] = tracked
        onEvent?(minimized ? .minimized : .restored, tracked)
    }

    private func setAppHidden(_ hidden: Bool, pid: pid_t) {
        let affected = windows.values
            .filter { $0.pid == pid && $0.isAppHidden != hidden }
            .sorted { $0.id < $1.id }  // Dictionaries have no order; keep the row predictable.
        for var tracked in affected {
            tracked.isAppHidden = hidden
            windows[tracked.window] = tracked
            onEvent?(hidden ? .hidden : .shown, tracked)
        }
    }

    private func focusChanged(in pid: pid_t) {
        // Background apps can change their own focused window; only the front app matters.
        guard observers[pid] != nil,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let window = AXWindow.focused(in: pid)
        else { return }
        add(window)  // Catches windows that weren't ready when they were created.
        guard window != lastFocused, let tracked = windows[window] else { return }
        lastFocused = window
        onEvent?(.focused, tracked)
    }
}
