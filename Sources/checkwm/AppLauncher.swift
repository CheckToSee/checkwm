import AppKit
import ApplicationServices

/// Finds apps by name and asks them for new windows.
enum AppLauncher {
    static let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

    /// Accepts an app's name, such as "Google Chrome", or the full path to it.
    static func find(_ name: String) -> URL? {
        if name.hasPrefix("/") {
            return FileManager.default.fileExists(atPath: name) ? URL(fileURLWithPath: name) : nil
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = [
            "/Applications", "\(home)/Applications", "/System/Applications",
            "/Applications/Utilities", "/System/Applications/Utilities",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications",  // Safari's real location.
        ]
        return folders.lazy.map { URL(fileURLWithPath: "\($0)/\(name).app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func findBrowser(_ name: String) -> URL? {
        guard name == "default" else { return find(name) }
        return NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
    }

    static func runningApp(at url: URL) -> NSRunningApplication? {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first
    }

    static func launch(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { NSLog("checkwm: could not open %@: %@", url.path, "\(error)") }
        }
    }

    /// Chooses the app's Cmd+N menu item. This works in any language and for any app that
    /// follows the Mac convention, without bringing the app forward first.
    static func requestNewWindow(in app: NSRunningApplication) -> Bool {
        guard let item = newWindowMenuItem(in: app.processIdentifier) else { return false }
        let error = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // Some apps answer only once the window is open, which can outlast our timeout.
        return error == .success || error == .cannotComplete
    }

    static func newWindowMenuItem(in pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard let menuBar = AXWindow.copyAttribute(kAXMenuBarAttribute, of: app),
              CFGetTypeID(menuBar) == AXUIElementGetTypeID()
        else { return nil }
        // Menu bar > menu title > menu > item, plus two more levels for a submenu.
        return commandN(in: menuBar as! AXUIElement, depth: 5)
    }

    private static func commandN(in element: AXUIElement, depth: Int) -> AXUIElement? {
        let key = AXWindow.copyAttribute(kAXMenuItemCmdCharAttribute, of: element) as? String
        if key == "N" {
            // 0 means Cmd with no other modifiers.
            let modifiers = AXWindow.copyAttribute(kAXMenuItemCmdModifiersAttribute, of: element) as? Int
            if modifiers == 0 { return element }
        }
        guard depth > 0 else { return nil }
        let children = AXWindow.copyAttribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
        return children.lazy.compactMap { commandN(in: $0, depth: depth - 1) }.first
    }
}
