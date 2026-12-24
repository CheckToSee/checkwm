import CoreGraphics

/// What we can know about a window that still holds after checkwm restarts.
public struct WindowTraits: Codable, Equatable {
    public var pid: Int32
    /// Tells a restarted app from the old one, since macOS reuses process IDs.
    public var appStarted: Double?
    public var titleHash: String
    public var frame: CGRect

    public init(pid: Int32, appStarted: Double?, titleHash: String, frame: CGRect) {
        self.pid = pid
        self.appStarted = appStarted
        self.titleHash = titleHash
        self.frame = frame
    }

    public func isSameApp(as other: WindowTraits) -> Bool {
        guard pid == other.pid else { return false }
        guard let a = appStarted, let b = other.appStarted else { return appStarted == other.appStarted }
        return abs(a - b) < 1
    }

    func hasSameFrame(as other: WindowTraits) -> Bool {
        abs(frame.minX - other.frame.minX) <= 2 && abs(frame.minY - other.frame.minY) <= 2
            && hasSameSize(as: other)
    }

    func hasSameSize(as other: WindowTraits) -> Bool {
        abs(frame.width - other.frame.width) <= 2 && abs(frame.height - other.frame.height) <= 2
    }
}

/// Pairs saved windows with current ones, as indices into the two arrays. The surest matches
/// are made first, so a window whose title changed can't take another window's place.
public func matchWindows(
    saved: [WindowTraits], current: [WindowTraits], exactOnly: Bool = false
) -> [(saved: Int, current: Int)] {
    var pairs: [(saved: Int, current: Int)] = []
    var savedLeft = Array(saved.indices)
    var currentLeft = Array(current.indices)

    func pair(_ s: Int, _ c: Int) {
        pairs.append((s, c))
        savedLeft.removeAll { $0 == s }
        currentLeft.removeAll { $0 == c }
    }

    let exact: (WindowTraits, WindowTraits) -> Bool = {
        $0.titleHash == $1.titleHash && $0.hasSameFrame(as: $1)
    }
    let looser: [(WindowTraits, WindowTraits) -> Bool] = [
        { $0.titleHash == $1.titleHash }, { $0.hasSameFrame(as: $1) }, { $0.hasSameSize(as: $1) },
    ]
    for test in exactOnly ? [exact] : [exact] + looser {
        for s in savedLeft {
            let match = currentLeft.first { saved[s].isSameApp(as: current[$0]) && test(saved[s], current[$0]) }
            if let match { pair(s, match) }
        }
    }
    if !exactOnly {
        // If an app has one window left on each side, it's almost certainly the same one.
        for s in savedLeft {
            let sameSaved = savedLeft.filter { saved[$0].isSameApp(as: saved[s]) }
            let sameCurrent = currentLeft.filter { current[$0].isSameApp(as: saved[s]) }
            if sameSaved.count == 1, sameCurrent.count == 1 { pair(s, sameCurrent[0]) }
        }
    }
    return pairs
}
