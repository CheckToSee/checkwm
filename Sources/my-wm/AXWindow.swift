import AppKit
import ApplicationServices

/// A window belonging to another app. All Accessibility calls on windows live here.
/// Frames use Accessibility coordinates: origin at the top-left of the primary display.
/// Two values are equal when they refer to the same window, so it can be a dictionary key.
struct AXWindow: Hashable {
    let element: AXUIElement

    /// Limits how long any Accessibility call may wait for an unresponsive app.
    static func setMessagingTimeout(seconds: Float) {
        // Setting it on the system-wide element applies it to this whole process.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    /// The focused window of the frontmost app, or nil if there isn't one.
    static func focused() -> AXWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid()  // We have no windows of our own.
        else { return nil }
        return focused(in: app.processIdentifier)
    }

    static func focused(in pid: pid_t) -> AXWindow? {
        let appElement = AXUIElementCreateApplication(pid)
        guard let value = copyAttribute(kAXFocusedWindowAttribute, of: appElement),
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        // Safe: the type was checked just above.
        return AXWindow(element: value as! AXUIElement)
    }

    /// The app's windows on the current desktop; macOS leaves out those on other Spaces.
    /// Returns nil if the app didn't answer, which is different from having no windows.
    static func all(in pid: pid_t) -> [AXWindow]? {
        guard let value = copyAttribute(kAXWindowsAttribute, of: AXUIElementCreateApplication(pid))
        else { return nil }
        return (value as? [AXUIElement])?.map { AXWindow(element: $0) }
    }

    var pid: pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    var title: String? {
        Self.copyAttribute(kAXTitleAttribute, of: element) as? String
    }

    var isMinimized: Bool {
        Self.copyAttribute(kAXMinimizedAttribute, of: element) as? Bool ?? false
    }

    /// True in native full screen (the green button), where the window has its own Space.
    var isFullScreen: Bool {
        // Apple provides no constant for this attribute name.
        Self.copyAttribute("AXFullScreen", of: element) as? Bool ?? false
    }

    /// Brings the window to the front and gives it keyboard focus.
    func focus() {
        guard let pid else { return }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        // Not kAXFrontmostAttribute: Firefox reports success for it but stays in the background.
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    /// Presses the window's close button, so the app can still ask about unsaved work.
    func close() {
        guard let button = Self.copyAttribute(kAXCloseButtonAttribute, of: element),
              CFGetTypeID(button) == AXUIElementGetTypeID()
        else {
            NSLog("my-wm: the focused window has no close button")
            return
        }
        let error = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        if error != .success {
            NSLog("my-wm: could not close the window (AXError %d)", error.rawValue)
        }
    }

    /// True for ordinary resizable windows; false for dialogs, sheets, palettes and so on.
    var isTileable: Bool {
        guard Self.copyAttribute(kAXRoleAttribute, of: element) as? String == kAXWindowRole,
              Self.copyAttribute(kAXSubroleAttribute, of: element) as? String == kAXStandardWindowSubrole
        else { return false }
        var resizable: DarwinBoolean = false
        let error = AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &resizable)
        return error == .success && resizable.boolValue
    }

    var frame: CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard read(kAXPositionAttribute, as: .cgPoint, into: &origin),
              read(kAXSizeAttribute, as: .cgSize, into: &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Asks the app to move and resize the window. The app may refuse or adjust the
    /// request, so read `frame` afterwards to learn what really happened.
    func setFrame(_ frame: CGRect) {
        // Size is set twice: the first may be limited by the old position, and the
        // move may not fit until the window has shrunk.
        write(kAXSizeAttribute, as: .cgSize, frame.size)
        write(kAXPositionAttribute, as: .cgPoint, frame.origin)
        write(kAXSizeAttribute, as: .cgSize, frame.size)
    }

    func setPosition(_ origin: CGPoint) {
        write(kAXPositionAttribute, as: .cgPoint, origin)
    }

    // MARK: - C API plumbing

    private static func copyAttribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return error == .success ? value : nil
    }

    private func read<T>(_ name: String, as type: AXValueType, into result: inout T) -> Bool {
        guard let value = Self.copyAttribute(name, of: element),
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return false }
        return withUnsafeMutablePointer(to: &result) {
            AXValueGetValue(value as! AXValue, type, $0)
        }
    }

    private func write<T>(_ name: String, as type: AXValueType, _ newValue: T) {
        guard let value = withUnsafePointer(to: newValue, { AXValueCreate(type, $0) }) else { return }
        let error = AXUIElementSetAttributeValue(element, name as CFString, value)
        if error != .success {
            NSLog("my-wm: could not set %@ (AXError %d)", name, error.rawValue)
        }
    }
}
