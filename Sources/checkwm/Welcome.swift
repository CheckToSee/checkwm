import AppKit
import ApplicationServices

/// The messages shown the first time someone runs checkwm.
enum Welcome {
    /// Explains the permission before macOS asks for it. Quits if the user declines.
    static func explainPermission() {
        let choice = show(
            title: "checkwm needs Accessibility permission",
            text: """
                macOS requires it for any app that moves other apps' windows. \
                checkwm doesn't record what you type or connect to the internet.

                After you continue, turn on checkwm in System Settings → Privacy & Security → \
                Accessibility. It will start by itself.
                """,
            buttons: ["Continue", "Quit"]
        )
        guard choice == .alertFirstButtonReturn else {
            NSApp.terminate(nil)
            return
        }
        // Shows the system prompt and adds checkwm to the list in System Settings.
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }

    /// Shown before the first layout, because having every window move is a surprise.
    static func explainTiling() {
        _ = show(
            title: "checkwm is ready",
            text: """
                Your windows will now be arranged side by side. The basics, with \
                Control + Option held down:

                H / L: focus the window to the left / right
                Shift + H / L: move the window
                S: stack the window below the ones on its left, or take it out
                J / K: focus the window below / above in a stack
                = / −: make the window wider / narrower
                1–9: switch workspace
                Shift + 1–9: send the window to a workspace
                F: fullscreen
                Q: close the window

                To see or change every shortcut, choose Edit Config from the numbered \
                boxes in the menu bar. Quit from there to stop tiling.
                """,
            buttons: ["Start Tiling"]
        )
    }

    private static func show(title: String, text: String, buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        // Without a Dock icon, the alert could otherwise open behind other windows.
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }
}
