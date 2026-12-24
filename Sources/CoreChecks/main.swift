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
check(state.active == 1 && state.activeRow == [1, 2, 3], "new windows join the active workspace")
state.send(2, to: 5)
check(state.activeRow == [1, 3] && state.workspace(of: 2) == 5, "send moves a window to another workspace")
check(state.active == 1 && state.activeFocus == 3, "sending doesn't switch workspace or change its focus")
state.activate(5)
check(state.activeRow == [2], "switching shows the other workspace")
state.add(4)
state.add(1)
check(state.activeRow == [2, 4] && state.workspace(of: 1) == 1, "a known window isn't added twice")
state.toggleFloating(4)
check(state.isFloating(4) && state.activeRow == [2] && state.workspace(of: 4) == 5, "floating leaves the row, not the workspace")
state.send(4, to: 1)
check(state.isFloating(4) && state.workspace(of: 4) == 1, "a floating window stays floating when sent")
state.activate(1)
state.toggleFloating(4)
check(state.activeRow == [1, 3, 4], "unfloating returns to the row")
state.remove(3)
check(state.activeRow == [1, 4] && state.activeFocus == nil, "closing forgets the window and its focus")
state.gatherAll()
check(Set(state.activeRow) == [1, 2, 4] && state.allWindows.count == 3, "gather brings every window here once")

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
check(after.activeRow == before.activeRow && after.occupied == [1, 6], "restoring keeps workspaces and order")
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
check(full.activeFullscreen == 2 && full.activeFocus == 2, "fullscreen fills the workspace")
check(full.activeRow == [1, 2, 3], "fullscreen keeps the row order")
full.toggleFullscreen(2)
check(full.activeFullscreen == nil, "toggling again ends fullscreen")
full.toggleFullscreen(2)
full.noteFocus(2)
check(full.activeFullscreen == 2, "refocusing the same window keeps fullscreen")
full.activate(4)
check(full.activeFullscreen == nil, "fullscreen belongs to one workspace")
full.activate(1)
check(full.activeFullscreen == 2, "fullscreen is still there on return")
full.noteFocus(3)
check(full.activeFullscreen == nil, "focusing another window ends fullscreen")
full.toggleFullscreen(1)
full.toggleFullscreen(3)
check(full.activeFullscreen == 3, "fullscreen can pass to another window")
full.send(3, to: 2)
check(full.activeFullscreen == nil, "sending the window away ends fullscreen")
full.toggleFullscreen(1)
full.toggleFloating(1)
check(full.activeFullscreen == nil && full.isFloating(1), "floating ends fullscreen")
full.toggleFullscreen(1)
full.remove(1)
check(full.activeFullscreen == nil, "closing the window ends fullscreen")
full.toggleFullscreen(2)
full.gatherAll()
check(full.activeFullscreen == nil && Set(full.activeRow) == [2, 3], "gathering shows everything")

print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
