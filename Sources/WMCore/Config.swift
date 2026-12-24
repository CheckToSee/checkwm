/// Something a shortcut can do.
public enum Command: Equatable {
    case focus(Direction)
    case focusFloating
    case move(Direction)
    case switchToWorkspace(Int)
    case sendToWorkspace(Int)
    case resize(Resize)
    case balance, stack, toggleGaps
    case fullscreen, float, close
    case openTerminal, openBrowser, openFiles
}

public enum Modifier: String {
    case ctrl, alt, shift, cmd
}

public struct KeyCombo: Hashable {
    public var key: String
    public var modifiers: Set<Modifier>

    public init(key: String, modifiers: Set<Modifier>) {
        self.key = key
        self.modifiers = modifiers
    }
}

/// The settings from the config file, on top of the defaults.
public struct Config {
    public var bindings: [KeyCombo: Command] = [:]
    public var terminal = ""
    public var browser = ""
    /// Whether gaps start out on. A shortcut can change it until the config is loaded again.
    public var gaps = false
    /// Between tiled windows and the edges of the screen.
    public var outerGap = 0
    /// Between tiled windows.
    public var innerGap = 0
    /// Lines that couldn't be used, described for the user. The rest still applies.
    public var problems: [String] = []

    /// Reads the defaults, then `text`, so the file only needs the lines the user changed.
    public init(_ text: String) {
        apply(Self.defaults)
        apply(text)
    }

    public static let defaults = """
        # Apps to open. "default" is the default browser from System Settings.
        set terminal Terminal
        set browser default

        # Space around tiled windows, in points: outer is along the screen edges, inner is
        # between windows. "gaps" is whether they start on or off.
        set gaps off
        set outer-gap 8
        set inner-gap 8

        # Open a new window
        bind ctrl+alt+return open-terminal
        bind ctrl+alt+b open-browser
        bind ctrl+alt+e open-files

        # Focus a window
        bind ctrl+alt+h focus left
        bind ctrl+alt+j focus down
        bind ctrl+alt+k focus up
        bind ctrl+alt+l focus right
        bind ctrl+alt+left focus left
        bind ctrl+alt+right focus right

        # Focus a floating window, or go back to the tiled ones
        bind ctrl+alt+space focus-floating

        # Move the focused window
        bind ctrl+alt+shift+h move left
        bind ctrl+alt+shift+j move down
        bind ctrl+alt+shift+k move up
        bind ctrl+alt+shift+l move right
        bind ctrl+alt+shift+left move left
        bind ctrl+alt+shift+right move right

        # Stack the focused window below the ones on its left, or take it out again
        bind ctrl+alt+s stack

        # Resize the focused window, or make all sizes equal again
        bind ctrl+alt+equal resize wider
        bind ctrl+alt+minus resize narrower
        bind ctrl+alt+shift+equal resize taller
        bind ctrl+alt+shift+minus resize shorter
        bind ctrl+alt+0 balance

        # Turn gaps on or off
        bind ctrl+alt+g toggle-gaps

        # Change the focused window
        bind ctrl+alt+f fullscreen
        bind ctrl+alt+shift+f float
        bind ctrl+alt+q close

        # Switch workspace
        \(workspaceLines("ctrl+alt", "workspace"))

        # Send the focused window to a workspace
        \(workspaceLines("ctrl+alt+shift", "send"))
        """

    /// A starting config file: every default, commented out.
    public static var template: String {
        let lines = defaults.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.isEmpty || line.hasPrefix("#") ? String(line) : "#\(line)"
        }
        return """
            # checkwm config. Remove the # in front of a setting to change it, then choose
            # "Reload Config" from the menu. Anything you leave out keeps its default.
            #
            # Modifiers: ctrl, alt (Option), shift, cmd
            # To turn a shortcut off: unbind ctrl+alt+q


            """ + lines.joined(separator: "\n") + "\n"
    }

    private static func workspaceLines(_ modifiers: String, _ command: String) -> String {
        (1...9).map { "bind \(modifiers)+\($0) \(command) \($0)" }.joined(separator: "\n")
    }

    // MARK: - Parsing

    private mutating func apply(_ text: String) {
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let first = words.first, !first.hasPrefix("#") else { continue }
            if let problem = applyLine(first, Array(words.dropFirst())) {
                problems.append("Line \(index + 1): \(problem)")
            }
        }
    }

    /// Returns a description of what's wrong, or nil if the line was fine.
    private mutating func applyLine(_ keyword: String, _ arguments: [String]) -> String? {
        switch keyword {
        case "set":
            guard arguments.count >= 2 else { return "\"set\" needs a name and a value" }
            let value = arguments.dropFirst().joined(separator: " ")  // App names can have spaces.
            switch arguments[0] {
            case "terminal": terminal = value
            case "browser": browser = value
            case "gaps":
                guard value == "on" || value == "off" else { return "\"gaps\" must be on or off" }
                gaps = value == "on"
            case "outer-gap", "inner-gap":
                guard let size = Int(value), (0...100).contains(size) else {
                    return "\"\(arguments[0])\" must be a whole number from 0 to 100"
                }
                if arguments[0] == "outer-gap" { outerGap = size } else { innerGap = size }
            default: return "unknown setting \"\(arguments[0])\""
            }
        case "bind":
            guard arguments.count >= 2 else { return "\"bind\" needs a shortcut and a command" }
            guard let combo = Self.combo(arguments[0]) else { return "can't use shortcut \"\(arguments[0])\"" }
            let words = Array(arguments.dropFirst())
            guard let command = Self.command(words) else {
                return "unknown command \"\(words.joined(separator: " "))\""
            }
            bindings[combo] = command
        case "unbind":
            guard arguments.count == 1, let combo = Self.combo(arguments[0]) else {
                return "\"unbind\" needs one shortcut"
            }
            bindings[combo] = nil
        default:
            return "expected set, bind or unbind, not \"\(keyword)\""
        }
        return nil
    }

    private static func combo(_ text: String) -> KeyCombo? {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.last, !key.isEmpty else { return nil }
        let modifiers = parts.dropLast().compactMap(Modifier.init(rawValue:))
        // Shift alone isn't enough: the shortcut would take over ordinary typing.
        guard modifiers.count == parts.count - 1, modifiers.contains(where: { $0 != .shift }) else { return nil }
        return KeyCombo(key: key, modifiers: Set(modifiers))
    }

    private static func command(_ words: [String]) -> Command? {
        switch (words.first, words.count) {
        case ("fullscreen", 1): return .fullscreen
        case ("float", 1): return .float
        case ("close", 1): return .close
        case ("stack", 1): return .stack
        case ("balance", 1): return .balance
        case ("toggle-gaps", 1): return .toggleGaps
        case ("focus-floating", 1): return .focusFloating
        case ("resize", 2): return Resize(rawValue: words[1]).map(Command.resize)
        case ("open-terminal", 1): return .openTerminal
        case ("open-browser", 1): return .openBrowser
        case ("open-files", 1): return .openFiles
        case ("focus", 2): return Direction(rawValue: words[1]).map(Command.focus)
        case ("move", 2): return Direction(rawValue: words[1]).map(Command.move)
        case ("workspace", 2): return workspace(words[1]).map(Command.switchToWorkspace)
        case ("send", 2): return workspace(words[1]).map(Command.sendToWorkspace)
        default: return nil
        }
    }

    private static func workspace(_ word: String) -> Int? {
        Int(word).flatMap { (1...9).contains($0) ? $0 : nil }
    }
}
