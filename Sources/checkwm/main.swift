import AppKit
import ApplicationServices
import ServiceManagement
import WMCore

/// Owns the menu bar item and responds to app lifecycle events.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    // Optional: the status item can only be created once the app has launched.
    private var statusItem: NSStatusItem?
    private let hotkeys = Hotkeys()
    private let windowManager = WindowManager()
    private var terminationSignal: DispatchSourceSignal?
    private var problems: [String] = []
    private let problemsItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Start at Login", action: nil, keyEquivalent: "")
    private let permissionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(permissionItem)
        menu.addItem(problemsItem)
        menu.addItem(.separator())
        let gatherItem = menu.addItem(
            withTitle: "Bring All Windows Here", action: #selector(gatherAllWindows), keyEquivalent: ""
        )
        gatherItem.target = self
        loginItem.target = self
        loginItem.action = #selector(toggleStartAtLogin)
        menu.addItem(loginItem)
        menu.addItem(withTitle: "Edit Config", action: #selector(openConfig), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reload Config", action: #selector(loadConfig), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Quit checkwm",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = workspaceIndicator(WorkspaceSummary(active: 1, shown: [1], occupied: []))
        item.menu = menu
        statusItem = item
        windowManager.onWorkspacesChange = { [weak item] summary in
            item?.button?.image = workspaceIndicator(summary)
        }
        quitCleanlyOnTerminationSignal()

        AXWindow.setMessagingTimeout(seconds: 0.5)
        loadConfig()
        if AXIsProcessTrusted() {
            windowManager.start()
        } else {
            Welcome.explainPermission()
            startWhenPermitted()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowManager.prepareToQuit()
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
            Welcome.explainTiling()
            windowManager.start()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.startWhenPermitted()
            }
        }
    }

    /// Reads the config file and replaces all shortcuts with the ones it describes.
    @objc private func loadConfig() {
        let config = ConfigFile.load()
        problems = config.problems
        if AppLauncher.find(config.terminal) == nil { problems.append("Can't find \(config.terminal)") }
        if AppLauncher.findBrowser(config.browser) == nil { problems.append("Can't find \(config.browser)") }

        windowManager.use(config)
        hotkeys.unregisterAll()
        for (combo, command) in config.bindings {
            let problem = hotkeys.register(combo) { [windowManager] in
                windowManager.perform(command, config: config)
            }
            if let problem { problems.append(problem) }
        }
        problems.forEach { NSLog("checkwm: config: %@", $0) }
        NSLog("checkwm: loaded %d shortcuts", config.bindings.count)
    }

    @objc private func toggleStartAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSLog("checkwm: could not change the login item: %@", "\(error)")
        }
        // The user turned it off in System Settings before, so only they can turn it back on.
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func openConfig() {
        // The file has no extension, so macOS needs to be told which app to use.
        let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        NSWorkspace.shared.open([ConfigFile.url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    // Called each time the menu opens, so the status shown is always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        permissionItem.title = AXIsProcessTrusted()
            ? "Accessibility: granted"
            : "Accessibility: not granted"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        problemsItem.isHidden = problems.isEmpty
        problemsItem.title = "Config problems"
        let details = NSMenu()
        problems.forEach { details.addItem(withTitle: $0, action: nil, keyEquivalent: "") }
        problemsItem.submenu = details
    }
}

let app = NSApplication.shared
// `delegate` is a weak reference, so this constant is what keeps the object alive.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // Menu bar only: no Dock icon.
app.run()
