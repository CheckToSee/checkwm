// A small stand-in for XCTest, which needs a full Xcode install.
import CoreGraphics
import Foundation
import WMCore

var failures = 0

func check(_ condition: Bool, _ name: String) {
    print(condition ? "ok    \(name)" : "FAIL  \(name)")
    if !condition { failures += 1 }
}

// A 1440x900 display with a 25pt menu bar and a 75pt Dock, in AppKit coordinates.
let visible = CGRect(x: 0, y: 75, width: 1440, height: 800)
let flipped = flipVertically(visible, primaryDisplayHeight: 900)
check(flipped == CGRect(x: 0, y: 25, width: 1440, height: 800), "flip puts the area below the menu bar")
check(flipVertically(flipped, primaryDisplayHeight: 900) == visible, "flipping twice returns the original")

// Odd sizes and a non-zero origin, where rounding and offset mistakes show up.
for area in [flipped, CGRect(x: 60, y: 25, width: 1381, height: 875)] {
    let label = "\(Int(area.width))x\(Int(area.height))"
    let left = half(of: area, toward: .left)
    let right = half(of: area, toward: .right)
    let top = half(of: area, toward: .up)
    let bottom = half(of: area, toward: .down)

    check(left.minX == area.minX && left.maxX == right.minX, "left half meets right half (\(label))")
    check(top.minY == area.minY && top.maxY == bottom.minY, "top half meets bottom half (\(label))")
    check(left.union(right) == area, "left and right cover the area (\(label))")
    check(top.union(bottom) == area, "top and bottom cover the area (\(label))")
    check(left.width == left.width.rounded() && top.height == top.height.rounded(),
          "halves have whole-number sizes (\(label))")
}

// Columns
check(columns(minWidths: [], in: flipped).isEmpty, "no windows, no columns")
check(columns(minWidths: [0], in: flipped) == [flipped], "one window fills the area")
for count in [2, 3, 5, 7, 12] {
    let area = CGRect(x: 60, y: 25, width: 1381, height: 875)
    let result = columns(minWidths: Array(repeating: 0, count: count), in: area)
    let widths = result.map(\.width)
    check(result.count == count, "\(count) columns: right number")
    check(zip(result, result.dropFirst()).allSatisfy { $0.maxX == $1.minX }, "\(count) columns: no gaps or overlaps")
    check(result.first!.minX == area.minX && result.last!.maxX == area.maxX, "\(count) columns: fill the width")
    check(result.allSatisfy { $0.minY == area.minY && $0.height == area.height }, "\(count) columns: full height")
    check(widths.max()! - widths.min()! <= 1, "\(count) columns: equal within a point")
}

// Columns with minimum widths
let screen = CGRect(x: 0, y: 25, width: 1440, height: 829)
func widths(_ minWidths: [CGFloat]) -> [CGFloat] { columns(minWidths: minWidths, in: screen).map(\.width) }
check(widths([500, 500, 0, 0]) == [500, 500, 220, 220], "wide windows get their minimum, others share the rest")
check(widths([300, 0, 0]) == [480, 480, 480], "a minimum below the equal share changes nothing")
check(widths([900, 280, 0]) == [900, 280, 260], "a shrinking share can reach another minimum")
check(widths([720, 720]) == [720, 720], "minimums that exactly fit")
check(widths([2000]) == [1440], "a minimum wider than the screen is capped")
let crowded = columns(minWidths: [500, 940, 500, 0], in: screen)
check(crowded.map(\.width) == [500, 940, 500, 100], "too crowded: everyone keeps their minimum")
check(crowded.allSatisfy { screen.contains($0) }, "too crowded: still on screen")
check(zip(crowded, crowded.dropFirst()).allSatisfy { $0.minX < $1.minX }, "too crowded: still in order")

// Row order
var row = TilingRow<Int>()
let everyone: Set = [1, 2, 3, 4]
row.insert(1, after: nil)
row.insert(2, after: 1)
row.insert(3, after: 1)
check(row.windows == [1, 3, 2], "new windows go right of the focused one")
row.insert(3, after: 2)
check(row.windows == [1, 3, 2], "inserting twice changes nothing")
row.insert(4, after: 99)
check(row.windows == [1, 3, 2, 4], "unknown neighbor means the end of the row")
row.move(3, toward: .right, among: everyone)
check(row.windows == [1, 2, 3, 4], "move right swaps with the neighbor")
row.move(3, toward: .left, among: everyone)
check(row.windows == [1, 3, 2, 4], "move left swaps with the neighbor")
row.move(1, toward: .left, among: everyone)
row.move(4, toward: .right, among: everyone)
row.move(3, toward: .up, among: everyone)
row.move(99, toward: .left, among: everyone)
check(row.windows == [1, 3, 2, 4], "impossible moves change nothing")
check(row.neighbor(of: 1, toward: .right, among: [1, 2, 4]) == 2, "focus skips a window on another desktop")
check(row.neighbor(of: 3, toward: .left, among: [3, 2, 4]) == nil, "no visible neighbor on that side")
row.move(1, toward: .right, among: [1, 2, 4])
check(row.windows == [2, 3, 1, 4], "move skips a window on another desktop")
row.remove(3)
row.remove(99)
check(row.windows == [2, 1, 4], "remove closes the gap")

// Workspaces
var state = WorkspaceState<Int>()
for window in 1...3 {
    state.add(window)
    state.noteFocus(window)
}
check(state.active == 1 && state.row(state.active) == [1, 2, 3], "new windows join the active workspace")
state.send(2, to: 5)
check(state.row(state.active) == [1, 3] && state.workspace(of: 2) == 5, "send moves a window to another workspace")
check(state.active == 1 && state.activeFocus == 3, "sending doesn't switch workspace or change its focus")
state.activate(5)
check(state.row(state.active) == [2], "switching shows the other workspace")
state.add(4)
state.add(1)
check(state.row(state.active) == [2, 4] && state.workspace(of: 1) == 1, "a known window isn't added twice")
state.toggleFloating(4)
check(state.isFloating(4) && state.row(state.active) == [2] && state.workspace(of: 4) == 5, "floating leaves the row, not the workspace")
state.send(4, to: 1)
check(state.isFloating(4) && state.workspace(of: 4) == 1, "a floating window stays floating when sent")
state.activate(1)
state.toggleFloating(4)
check(state.row(state.active) == [1, 3, 4], "unfloating returns to the row")
state.remove(3)
check(state.row(state.active) == [1, 4] && state.activeFocus == nil, "closing forgets the window and its focus")
state.gatherAll()
check(Set(state.row(state.active)) == [1, 2, 4] && state.allWindows.count == 3, "gather brings every window here once")

// Occupied workspaces
var busy = WorkspaceState<Int>()
check(busy.occupied.isEmpty, "no windows, nothing occupied")
for window in 1...3 { busy.add(window) }
busy.send(1, to: 7)
busy.toggleFloating(2)
busy.send(2, to: 4)
check(busy.occupied == [1, 4, 7], "tiled and floating windows both count as occupied")
busy.remove(1)
busy.activate(9)
check(busy.occupied == [1, 4], "empty workspaces don't count, even the active one")

// Restoring placements
var before = WorkspaceState<Int>()
for window in [1, 2, 3, 4] { before.add(window) }
before.move(4, toward: .left, among: [1, 2, 3, 4])
before.toggleFloating(2)
before.send(1, to: 6)
before.toggleFullscreen(3)
var after = WorkspaceState<Int>()
for window in [4, 3, 2, 1] { after.add(window) }  // Found in a different order.
for window in before.allWindows { after.restore(window, to: before.placement(of: window)!) }
check(after.row(after.active) == before.row(before.active) && after.occupied == [1, 6], "restoring keeps workspaces and order")
check([1, 2, 3, 4].allSatisfy { after.placement(of: $0) == before.placement(of: $0) },
      "restoring keeps floating, focus and fullscreen")

// Recognizing windows after a restart
func traits(_ pid: Int32, _ title: String, x: CGFloat = 0, width: CGFloat = 500, started: Double? = 100) -> WindowTraits {
    WindowTraits(pid: pid, appStarted: started, titleHash: title,
                 frame: CGRect(x: x, y: 25, width: width, height: 875))
}
func matches(_ saved: [WindowTraits], _ current: [WindowTraits], exactOnly: Bool = false) -> [Int: Int] {
    let pairs = matchWindows(saved: saved, current: current, exactOnly: exactOnly)
    return Dictionary(uniqueKeysWithValues: pairs.map { ($0.saved, $0.current) })
}
let a = traits(1, "a"), b = traits(1, "b", x: 500)
check(matches([a, b], [b, a]) == [0: 1, 1: 0], "matches whatever the order")
check(matches([a, b], [traits(1, "new", x: 500), a]) == [0: 1, 1: 0], "a changed title still matches by position")
check(matches([a, b], [traits(1, "b"), traits(1, "a", x: 500)]) == [0: 1, 1: 0], "title beats position")
check(matches([a], [traits(2, "a")]).isEmpty, "never matches another app")
check(matches([a], [traits(1, "a", started: 200)]).isEmpty, "never matches a restarted app")
check(matches([a], [traits(1, "z", x: 9, width: 300)]) == [0: 0], "an app's only window matches anyway")
check(matches([a, b], [traits(1, "z", x: 9, width: 300)]).isEmpty, "an unclear match is left alone")
check(matches([a], [traits(1, "a", x: 9)], exactOnly: true).isEmpty, "exact matching needs title and position")
check(matches([a, a], [a, a]).count == 2, "identical windows are each used once")

// Config
func ctrlAlt(_ key: String, shift: Bool = false) -> KeyCombo {
    KeyCombo(key: key, modifiers: shift ? [.ctrl, .alt, .shift] : [.ctrl, .alt])
}
let standard = Config("")
check(standard.problems.isEmpty && standard.bindings.count == 36, "the defaults are valid")
check(standard.bindings[ctrlAlt("h")] == .focus(.left) && standard.bindings[ctrlAlt("h", shift: true)] == .move(.left),
      "default focus and move")
check(standard.bindings[ctrlAlt("9", shift: true)] == .sendToWorkspace(9), "default workspace shortcuts")
check(standard.bindings[ctrlAlt("return")] == .openTerminal && standard.bindings[ctrlAlt("b")] == .openBrowser
      && standard.bindings[ctrlAlt("e")] == .openFiles, "default app shortcuts")
check(Config(Config.template).bindings == standard.bindings && Config(Config.template).problems.isEmpty,
      "the untouched template changes nothing")
let custom = Config("""
    set browser Google Chrome
      # a comment
    bind Cmd+Shift+H workspace 3
    bind ctrl+alt+h close
    unbind ctrl+alt+q
    """)
check(custom.problems.isEmpty && custom.browser == "Google Chrome" && custom.terminal == "Terminal",
      "app names can contain spaces")
check(custom.bindings[KeyCombo(key: "h", modifiers: [.cmd, .shift])] == .switchToWorkspace(3), "adding a shortcut")
check(custom.bindings[ctrlAlt("h")] == .close, "replacing a default shortcut")
check(custom.bindings[ctrlAlt("q")] == nil, "removing a default shortcut")
let broken = Config("""
    bind ctrl+alt+x explode
    bind h focus left
    bind shift+h focus left
    bind ctrl+hyper+h focus left
    bind ctrl+ focus left
    bind ctrl+alt+x focus sideways
    bind ctrl+alt+x workspace 10
    set color blue
    hello
    bind ctrl+alt+z float
    """)
check(broken.problems.count == 9 && broken.problems[0].hasPrefix("Line 1:"), "bad lines are reported with their number")
check(broken.bindings[ctrlAlt("z")] == .float && broken.bindings.count == 37, "good lines still apply")

// Fullscreen
var full = WorkspaceState<Int>()
for window in 1...3 { full.add(window) }
full.toggleFullscreen(2)
check(full.fullscreenWindow(in: full.active) == 2 && full.activeFocus == 2, "fullscreen fills the workspace")
check(full.row(full.active) == [1, 2, 3], "fullscreen keeps the row order")
full.toggleFullscreen(2)
check(full.fullscreenWindow(in: full.active) == nil, "toggling again ends fullscreen")
full.toggleFullscreen(2)
full.noteFocus(2)
check(full.fullscreenWindow(in: full.active) == 2, "refocusing the same window keeps fullscreen")
full.activate(4)
check(full.fullscreenWindow(in: full.active) == nil, "fullscreen belongs to one workspace")
full.activate(1)
check(full.fullscreenWindow(in: full.active) == 2, "fullscreen is still there on return")
full.noteFocus(3)
check(full.fullscreenWindow(in: full.active) == nil, "focusing another window ends fullscreen")
full.toggleFullscreen(1)
full.toggleFullscreen(3)
check(full.fullscreenWindow(in: full.active) == 3, "fullscreen can pass to another window")
full.send(3, to: 2)
check(full.fullscreenWindow(in: full.active) == nil, "sending the window away ends fullscreen")
full.toggleFullscreen(1)
full.toggleFloating(1)
check(full.fullscreenWindow(in: full.active) == nil && full.isFloating(1), "floating ends fullscreen")
full.toggleFullscreen(1)
full.remove(1)
check(full.fullscreenWindow(in: full.active) == nil, "closing the window ends fullscreen")
full.toggleFullscreen(2)
full.gatherAll()
check(full.fullscreenWindow(in: full.active) == nil && Set(full.row(full.active)) == [2, 3], "gathering shows everything")

// Display geometry: a laptop with a taller monitor on its right and another display above it.
func display(_ id: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Display {
    let frame = CGRect(x: x, y: y, width: width, height: height)
    return Display(id: id, frame: frame, area: CGRect(x: x, y: y + 25, width: width, height: height - 25))
}
let laptop = display("laptop", 0, 0, 1440, 900)
let right = display("right", 1440, -300, 1920, 1200)
let above = display("above", 0, -1080, 1440, 1080)
let desk = [laptop, right, above]
check(neighbor(of: laptop, toward: .right, in: desk)?.id == "right", "a display on the right")
check(neighbor(of: right, toward: .left, in: [laptop, right])?.id == "laptop", "and back to the left")
check(neighbor(of: laptop, toward: .up, in: desk)?.id == "above", "a display above")
check(neighbor(of: laptop, toward: .left, in: desk) == nil, "nothing on the left")
let row3 = [laptop, display("b", 1440, 0, 1440, 900), display("c", 2880, 0, 1440, 900)]
check(neighbor(of: row3[2], toward: .left, in: row3)?.id == "b", "the nearest display wins")
check(display(for: CGRect(x: 1300, y: 0, width: 500, height: 500), in: desk)?.id == "right", "a window belongs where most of it is")
check(display(for: CGRect(x: 9000, y: 0, width: 500, height: 500), in: desk)?.id == "right", "a lost window belongs to the nearest display")
check(centered(CGSize(width: 9999, height: 400), in: laptop.area) == CGRect(x: 0, y: 263, width: 1440, height: 400),
      "centering shrinks windows that are too big")

// Parking must never leave more than a sliver visible, whatever the arrangement.
struct SeededGenerator: RandomNumberGenerator {  // Repeatable, so a failure can be investigated.
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
var generator = SeededGenerator(state: 1)
func mostVisible(_ displays: [Display]) -> CGFloat {
    var worst: CGFloat = 0
    for display in displays {
        for size in [CGSize(width: 500, height: 875), CGSize(width: 3000, height: 1500), CGSize(width: 200, height: 100)] {
            let spot = parkingSpot(for: size, on: display, in: displays)
            for lift in [0, parkingSlack] {  // macOS may push the window up.
                let frame = CGRect(x: spot.x, y: spot.y - lift, width: size.width, height: size.height)
                let visible = displays.map { other -> CGFloat in
                    let overlap = other.frame.intersection(frame)
                    return overlap.isNull ? 0 : overlap.width * overlap.height
                }
                worst = max(worst, visible.reduce(0, +))
            }
        }
    }
    return worst
}
check(parkingSpot(for: CGSize(width: 500, height: 875), on: laptop, in: [laptop]) == CGPoint(x: 1439, y: 899),
      "one display: bottom-right, as before")
check(mostVisible([laptop, right]) <= 102 && mostVisible(desk) <= 102 && mostVisible(row3) <= 102, "parking hides windows on common setups")
var worstParking: CGFloat = 0
for _ in 0..<2000 {
    // Attach each new display to a random side of an existing one, like System Settings does.
    var setup = [laptop]
    for index in 1...Int.random(in: 1...4, using: &generator) {
        let anchor = setup.randomElement(using: &generator)!.frame
        let width = CGFloat.random(in: 800...3000, using: &generator).rounded()
        let height = CGFloat.random(in: 600...2000, using: &generator).rounded()
        let slide = CGFloat.random(in: -500...500, using: &generator).rounded()
        let origin = [
            CGPoint(x: anchor.maxX, y: anchor.minY + slide), CGPoint(x: anchor.minX - width, y: anchor.minY + slide),
            CGPoint(x: anchor.minX + slide, y: anchor.maxY), CGPoint(x: anchor.minX + slide, y: anchor.minY - height),
        ].randomElement(using: &generator)!
        let new = display("d\(index)", origin.x, origin.y, width, height)
        if setup.allSatisfy({ $0.frame.intersection(new.frame).isEmpty }) { setup.append(new) }
    }
    worstParking = max(worstParking, mostVisible(setup))
}
check(worstParking <= 102, "parking hides windows on 2000 random setups")

// Workspaces on displays
var multi = WorkspaceState<Int>()
for window in 1...4 { multi.add(window) }
multi.setDisplays(["A"])
check(multi.active == 1 && multi.focusedDisplay == "A", "one display behaves as before")
multi.setDisplays(["A", "B"])
check(multi.workspace(on: "A") == 1 && multi.workspace(on: "B") == 2, "a new display gets an empty workspace")
check(multi.active == 1, "connecting a display doesn't move focus")
multi.move(4, toward: .right, ontoDisplay: "B")
multi.move(3, toward: .right, ontoDisplay: "B")
check(multi.row(2) == [3, 4] && multi.focusedDisplay == "B" && multi.activeFocus == 3, "moving right enters on the left, with focus")
multi.move(3, toward: .left, ontoDisplay: "A")
check(multi.row(1) == [1, 2, 3] && multi.active == 1, "moving left enters on the right")
multi.activate(2)
check(multi.focusedDisplay == "B" && multi.workspace(on: "A") == 1, "a visible workspace is focused where it is")
multi.activate(5)
check(multi.workspace(on: "B") == 5 && multi.workspace(on: "A") == 1, "a hidden workspace opens on the focused display")
multi.focusDisplay("A")
multi.activate(2)
check(multi.workspace(on: "B") == 2 && multi.focusedDisplay == "B", "a workspace returns to its own display")
multi.noteFocus(1)
check(multi.focusedDisplay == "A", "clicking a window focuses its display")
multi.noteFocus(4)
multi.setDisplays(["A"])
check(multi.active == 2 && multi.workspace(on: "A") == 2, "unplugging the focused display keeps its workspace on screen")
multi.setDisplays(["A", "B"])
check(multi.workspace(on: "B") == 2 && multi.workspace(on: "A") == 1 && multi.focusedDisplay == "B", "plugging back in restores both")
multi.noteFocus(1)
multi.setDisplays(["A"])
check(multi.active == 1 && multi.workspace(of: 4) == 2 && multi.display(showing: 2) == nil, "unplugging another display hides its workspace but keeps it")
multi.setDisplays(["A", "B"])
check(multi.workspace(on: "B") == 2 && multi.active == 1, "plugging it back in restores it without moving focus")
multi.setDisplays(["A"])
multi.activate(2)
check(multi.workspace(on: "A") == 2, "it can be used while unplugged")
multi.activate(1)
multi.setDisplays(["B", "A"])
check(multi.workspace(on: "B") == 2 && multi.workspace(on: "A") == 1, "and still goes home afterwards")
multi.focusDisplay("A")
multi.setDisplays(["C"])
check(multi.displays == ["C"] && multi.active == 1, "swapping every display keeps the current workspace")
var reloaded = WorkspaceState<Int>()
reloaded.restoreDisplays(multi.displayState)
reloaded.setDisplays(["C"])
check(reloaded.displayState == multi.displayState, "display assignments survive saving")
var damaged = multi.displayState
damaged.shown = ["A": 1, "B": 1]
damaged.focused = "A"
reloaded.restoreDisplays(damaged)
check(reloaded.displayState == multi.displayState, "a damaged save is ignored")

// Random actions: whatever happens, no window may be lost and no workspace shown twice.
var broke: String?
runs: for seed in 0..<300 {
    var random = SeededGenerator(state: UInt64(seed))
    var state = WorkspaceState<Int>()
    var open: Set<Int> = []
    for step in 0..<200 {
        let action = Int.random(in: 0..<12, using: &random)
        let number = Int.random(in: 1...9, using: &random)
        let direction = [Direction.left, .right, .up, .down].randomElement(using: &random)!
        let window = open.sorted().randomElement(using: &random)
        switch (action, window) {
        case (0, _), (1, _): state.add(step); open.insert(step)
        case (2, _):
            let before = state.active
            state.setDisplays(Array(["A", "B", "C", "D"].shuffled(using: &random).prefix(Int.random(in: 1...4, using: &random))))
            if state.active != before { broke = "active workspace after display change" }
        case (3, _):
            state.activate(number)
            if state.active != number { broke = "activate" }
        case (4, let window?): state.send(window, to: number)
        case (5, let window?): state.remove(window); open.remove(window)
        case (6, let window?): state.toggleFloating(window)
        case (7, let window?): state.toggleFullscreen(window)
        case (8, let window?): state.noteFocus(window)
        case (9, let window?): state.move(window, toward: direction, ontoDisplay: state.displays.randomElement(using: &random)!)
        case (10, let window?): state.move(window, toward: direction, among: open)
        case (11, _) where number == 1: state.gatherAll()
        default: break
        }
        let shown = state.displays.compactMap(state.workspace(on:))
        if shown.count != state.displays.count || Set(shown).count != shown.count { broke = "shown" }
        if !state.displays.contains(state.focusedDisplay) { broke = "focused display" }
        if state.allWindows.count != open.count || Set(state.allWindows) != open { broke = "windows" }
        if !open.allSatisfy({ (1...9).contains(state.workspace(of: $0) ?? 0) }) { broke = "workspace of window" }
        for workspace in 1...9 {
            if let full = state.fullscreenWindow(in: workspace), state.workspace(of: full) != workspace { broke = "fullscreen" }
        }
        var copy = WorkspaceState<Int>()
        copy.restoreDisplays(state.displayState)
        if copy.displayState != state.displayState { broke = "saving" }
        if let what = broke { broke = "\(what) (seed \(seed), step \(step), action \(action))"; break runs }
    }
}
check(broke == nil, "60000 random actions keep everything consistent\(broke.map { ": " + $0 } ?? "")")

print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
