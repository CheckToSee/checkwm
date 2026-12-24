import AppKit
import CryptoKit
import WMCore

/// The arrangement of windows, kept in a file so it survives restarting checkwm.
struct SavedState: Codable {
    struct Window: Codable {
        var traits: WindowTraits
        var placement: Placement
        var frameBeforeParking: CGRect?
    }

    var active: Int
    /// Missing from files saved before checkwm supported several displays.
    var displays: DisplayState?
    var windows: [Window]

    private static let file = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("checkwm/state.json")

    /// Returns nil if nothing usable was saved, for example after the Mac restarted.
    static func load() -> SavedState? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            var state = try JSONDecoder().decode(SavedState.self, from: data)
            state.windows.removeAll { !$0.isAppStillRunning }
            return state.windows.isEmpty ? nil : state
        } catch {
            NSLog("checkwm: ignoring unreadable saved state: %@", "\(error)")
            return nil
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(
                at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
        } catch {
            NSLog("checkwm: could not save state: %@", "\(error)")
        }
    }
}

extension SavedState.Window {
    var isAppStillRunning: Bool {
        guard let app = NSRunningApplication(processIdentifier: traits.pid) else { return false }
        let running = WindowTraits(
            pid: traits.pid, appStarted: app.launchDate?.timeIntervalSinceReferenceDate,
            titleHash: "", frame: .zero
        )
        return traits.isSameApp(as: running)
    }
}

extension AXWindow {
    /// Returns nil if the app doesn't answer.
    var traits: WindowTraits? {
        guard let pid, let frame else { return nil }
        // Titles can be private, so only a hash is ever stored.
        let hash = SHA256.hash(data: Data((title ?? "").utf8))
        return WindowTraits(
            pid: pid,
            appStarted: NSRunningApplication(processIdentifier: pid)?.launchDate?.timeIntervalSinceReferenceDate,
            titleHash: hash.map { String(format: "%02x", $0) }.joined(),
            frame: frame
        )
    }
}
