import AppKit
import ApplicationServices
import Carbon.HIToolbox
import WMCore

/// Owns the menu bar item and responds to app lifecycle events.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    // Optional: the status item can only be created once the app has launched.
    private var statusItem: NSStatusItem?
    private let hotkeys = Hotkeys()
    private let windowManager = WindowManager()
    private var terminationSignal: DispatchSourceSignal?
    private let permissionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        let gatherItem = menu.addItem(
            withTitle: "Bring All Windows Here", action: #selector(gatherAllWindows), keyEquivalent: ""
        )
        gatherItem.target = self
        menu.addItem(
            withTitle: "Quit my-wm",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = workspaceIndicator(active: 1, occupied: [])
        item.menu = menu
        statusItem = item
        windowManager.onWorkspacesChange = { [weak item] active, occupied in
            item?.button?.image = workspaceIndicator(active: active, occupied: occupied)
        }
        quitCleanlyOnTerminationSignal()

        requestAccessibilityPermission()
        AXWindow.setMessagingTimeout(seconds: 0.5)
        registerHotkeys()
        startWhenPermitted()
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowManager.restoreParkedWindows()
    }

    @objc private func gatherAllWindows() {
        windowManager.gatherAllWindows()
    }

    /// `pkill` normally ends an app on the spot, which would leave parked windows out of view.
    private func quitCleanlyOnTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminationSignal = source
    }

    /// Checks once a second until permission is granted, then starts tracking windows.
    private func startWhenPermitted() {
        if AXIsProcessTrusted() {
            windowManager.start()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.startWhenPermitted()
            }
        }
    }

    private func registerHotkeys() {
        let modifiers = controlKey | optionKey
        let bindings: [(key: Int, direction: Direction)] = [
            (kVK_ANSI_H, .left), (kVK_ANSI_J, .down), (kVK_ANSI_K, .up), (kVK_ANSI_L, .right),
            (kVK_LeftArrow, .left), (kVK_RightArrow, .right),
        ]
        // As in i3: the plain keys change focus, and adding Shift moves the window.
        for (key, direction) in bindings {
            hotkeys.register(key: key, modifiers: modifiers) { [windowManager] in
                windowManager.focusNeighbor(toward: direction)
            }
            hotkeys.register(key: key, modifiers: modifiers | shiftKey) { [windowManager] in
                windowManager.moveFocusedWindow(to: direction)
            }
        }
        hotkeys.register(key: kVK_ANSI_F, modifiers: modifiers) { [windowManager] in
            windowManager.toggleFullscreen()
        }
        hotkeys.register(key: kVK_ANSI_F, modifiers: modifiers | shiftKey) { [windowManager] in
            windowManager.toggleFloating()
        }
        hotkeys.register(key: kVK_ANSI_Q, modifiers: modifiers) { [windowManager] in
            windowManager.closeFocusedWindow()
        }
        // The key codes for the digits aren't consecutive, so they have to be listed.
        let digits = [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        ]
        for (index, key) in digits.enumerated() {
            hotkeys.register(key: key, modifiers: modifiers) { [windowManager] in
                windowManager.switchToWorkspace(index + 1)
            }
            hotkeys.register(key: key, modifiers: modifiers | shiftKey) { [windowManager] in
                windowManager.sendFocusedWindow(toWorkspace: index + 1)
            }
        }
    }

    // Called each time the menu opens, so the status shown is always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        permissionItem.title = AXIsProcessTrusted()
            ? "Accessibility: granted"
            : "Accessibility: not granted"
    }

    /// Shows the system prompt if permission is missing; does nothing if already granted.
    private func requestAccessibilityPermission() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }
}

let app = NSApplication.shared
// `delegate` is a weak reference, so this constant is what keeps the object alive.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // Menu bar only: no Dock icon.
app.run()
