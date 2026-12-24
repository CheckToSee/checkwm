import Foundation
import WMCore

/// The user's config file, at ~/.config/my-wm/config.
enum ConfigFile {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/my-wm/config")

    static func load() -> Config {
        createIfMissing()
        do {
            return Config(try String(contentsOf: url, encoding: .utf8))
        } catch {
            var config = Config("")
            config.problems.append("Can't read \(url.path); using the defaults")
            return config
        }
    }

    private static func createIfMissing() {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Config.template.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSLog("my-wm: could not create the config file: %@", "\(error)")
        }
    }
}
