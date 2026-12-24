# checkwm

A small tiling window manager for macOS. It arranges your windows side by side, gives you nine
workspaces, and is driven from the keyboard.

- Windows tile automatically in a row, and can be stacked and resized
- Any window can float above the others or fill the screen
- Optional gaps between windows and around the screen edges
- Nine workspaces, shown as numbered boxes in the menu bar
- Multiple displays, each showing its own workspace
- Shortcuts you can change in a plain text config file
- Your arrangement is kept when checkwm restarts

## Install

You need macOS 14 or later and Swift 5.10 or later, which comes with Xcode or its Command Line
Tools (`xcode-select --install`).

From a copy of this repository, run:

```sh
./scripts/install.sh
```

This builds checkwm, moves it to `/Applications` and starts it. Run it again to update.

On first launch, checkwm asks for Accessibility permission, which macOS requires for any app that
moves other apps' windows. Turn it on in **System Settings → Privacy & Security → Accessibility**,
and checkwm starts by itself. It doesn't record what you type or connect to the internet.

To open it automatically, choose **Start at Login** from the menu.

### Signing

The build is signed with a certificate named `my-wm-dev` if you have one, and ad hoc otherwise.
With ad hoc signing, macOS may ask for Accessibility permission again after each rebuild. To avoid
that, use your own code signing certificate:

```sh
SIGN_IDENTITY="Your Certificate Name" ./scripts/install.sh
```

## Shortcuts

All of the defaults use **Control + Option**, plus the keys below.

| Keys | Action |
|---|---|
| `H` / `L` or `←` / `→` | Focus the window to the left / right |
| `J` / `K` | Focus the window below / above |
| `Shift` + `H` / `L` or `←` / `→` | Move the window left / right |
| `Shift` + `J` / `K` | Move the window down / up |
| `S` | Stack the window below the ones on its left, or take it out |
| `=` / `-` | Make the window wider / narrower |
| `Shift` + `=` / `-` | Make a stacked window taller / shorter |
| `0` | Make all sizes in the workspace equal again |
| `F` | Fill the screen with the window, or go back |
| `Shift` + `F` | Float the window, or tile it again |
| `Space` | Focus the last used floating window, or go back to the tiled ones |
| `G` | Turn gaps on or off |
| `Q` | Close the window |
| `1`–`9` | Switch to a workspace |
| `Shift` + `1`–`9` | Send the window to a workspace |
| `Return` | Open a terminal window |
| `B` | Open a browser window |
| `E` | Open a Finder window |

When there's no window left in a direction, focusing or moving continues onto the next display.
Moving a floating window snaps it to that half of the screen.

If you switch between several keyboard layouts, macOS may already use Control + Option + Space to
change input source. Turn that off in System Settings, or bind `focus-floating` to something else.

## Menu bar

Each workspace in use has a numbered box. The current one is filled in, and those showing on other
displays are lightly shaded. Click the boxes to open the menu, where you can:

- bring all windows into the current workspace
- edit or reload the config
- turn Start at Login on or off
- quit, which puts hidden windows back on screen

## Configuration

The config file is `~/.config/checkwm/config`. checkwm creates it with every default listed and
commented out, so you only need to add or uncomment what you want to change. Choose **Edit Config**
from the menu to open it, then **Reload Config** to apply your changes.

Updating checkwm doesn't change your config file. New settings and shortcuts use their defaults
until you add them yourself.

```
# Apps to open, by name or full path. "default" is your default browser.
set terminal iTerm
set browser Google Chrome

# Space around tiled windows, in points from 0 to 100
set gaps on
set outer-gap 12
set inner-gap 6

# Add or replace a shortcut
bind ctrl+alt+x close

# Turn a shortcut off
unbind ctrl+alt+q
```

Gaps are off by default, and 8 points wide once turned on. `outer-gap` is the space along the
screen edges and `inner-gap` the space between windows. `set gaps` decides how they start out; the
shortcut turns them on or off until checkwm restarts or the config is reloaded. Fullscreen windows
have no gaps.

If a line can't be used, the rest still applies, and the menu shows **Config problems** with the
details.

**Modifiers:** `ctrl`, `alt` (Option), `shift` and `cmd`. A shortcut needs at least one besides
`shift`.

**Keys:** letters, digits, `left`, `right`, `up`, `down`, `return`, `space`, `tab`, `escape`,
`delete`, `minus`, `equal`, `comma`, `period`, `slash`, `semicolon`, `quote`, `grave`,
`leftbracket`, `rightbracket` and `backslash`.

**Commands:**

| Command | Values |
|---|---|
| `focus`, `move` | `left`, `right`, `up`, `down` |
| `resize` | `wider`, `narrower`, `taller`, `shorter` |
| `workspace`, `send` | `1` to `9` |
| `stack`, `balance`, `toggle-gaps`, `fullscreen`, `float`, `focus-floating`, `close` | none |
| `open-terminal`, `open-browser`, `open-files` | none |

## Good to know

- **Hidden windows leave a sliver.** macOS has no public way to hide a single window without
  minimizing it, so checkwm moves windows in other workspaces past a bottom corner of the screen,
  where about a point stays visible.
- **Some apps have a minimum size.** checkwm learns it and makes room. If everything can't fit,
  windows overlap.
- **Arrangements last as long as the apps do.** A window's place is remembered when checkwm
  restarts, but not after its app quits or the Mac restarts.

## Development

| Path | Contents |
|---|---|
| `Sources/WMCore` | Layout, workspace and config logic, with no AppKit or Accessibility code |
| `Sources/checkwm` | The app: windows, shortcuts and the menu bar |
| `Sources/CoreChecks` | Checks for `WMCore` |

```sh
swift run -c release CoreChecks   # Run the checks
./scripts/bundle.sh               # Build build/checkwm.app without installing it
```

## License

[MIT](LICENSE)
