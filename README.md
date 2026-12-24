# checkwm

A tiling window manager for macOS, inspired by i3. Windows are laid out in a row and can be
stacked, resized, floated or made fullscreen. There are nine workspaces, and each display shows
its own.


https://github.com/user-attachments/assets/6583a76a-a3fb-45df-a3c5-fd13fd769ca2


## Install

Needs macOS 14+ and Swift 5.10+ (Xcode or the Command Line Tools).

```sh
git clone https://github.com/CheckToSee/checkwm.git
cd checkwm
./scripts/install.sh
```

This builds the app, puts it in `/Applications` and starts it. To update, `git pull` and run it
again. macOS will ask you to give checkwm Accessibility permission, which it needs to move windows.

The build is ad hoc signed unless you have a certificate called `my-wm-dev`, so macOS may forget
the permission after a rebuild. If you have your own signing certificate, use that:

```sh
SIGN_IDENTITY="Certificate Name" ./scripts/install.sh
```

## Shortcuts

These all use Ctrl + Option. The left and right arrow keys work in place of H and L.

| Keys | Action |
|---|---|
| H / J / K / L | focus left / down / up / right |
| Shift + H / J / K / L | move window |
| S | stack window under the ones to its left, or unstack it |
| = / - | wider / narrower |
| Shift + = / - | taller / shorter (stacked windows) |
| 0 | reset sizes |
| G | toggle gaps |
| F | toggle fullscreen |
| Shift + F | toggle floating |
| Space | switch focus between floating and tiled windows |
| Q | close window |
| 1-9 | go to workspace |
| Shift + 1-9 | send window to workspace |
| Return / B / E | new terminal / browser / Finder window |

Focusing or moving past the last window goes to the next display. Moving a floating window snaps it
to that half of the screen.

With several keyboard layouts, macOS may already use Ctrl + Option + Space to switch between them.

## Config

The config is at `~/.config/checkwm/config`, or pick Edit Config from the menu bar. It's created
with all the defaults commented out. Pick Reload Config after changing it.

```
set terminal iTerm
set browser Google Chrome

set gaps on
set outer-gap 12
set inner-gap 6

bind ctrl+alt+x close
unbind ctrl+alt+q
```

| Command | Values |
|---|---|
| `focus`, `move` | `left`, `right`, `up`, `down` |
| `resize` | `wider`, `narrower`, `taller`, `shorter` |
| `workspace`, `send` | `1` to `9` |
| `stack`, `balance`, `toggle-gaps` | |
| `fullscreen`, `float`, `focus-floating`, `close` | |
| `open-terminal`, `open-browser`, `open-files` | |

| Setting | Values | Default |
|---|---|---|
| `terminal` | app name or path | `Terminal` |
| `browser` | app name or path | `default` |
| `gaps` | `on`, `off` | `off` |
| `outer-gap`, `inner-gap` | `0` to `100` | `8` |

Modifiers are `ctrl`, `alt`, `shift` and `cmd`. Key names are in
[Hotkeys.swift](Sources/checkwm/Hotkeys.swift). Mistakes in the file show up in the menu under
Config problems.

## Known issues

- Windows on other workspaces are moved off the corner of the screen, so a sliver stays visible.
- Some apps have a minimum size. If everything doesn't fit, windows overlap.
- The layout survives restarting checkwm, but not the Mac.

## Development

| Path | Contents |
|---|---|
| `Sources/WMCore` | layout, workspace and config logic |
| `Sources/checkwm` | the app |
| `Sources/CoreChecks` | tests, run with `swift run -c release CoreChecks` |

## License

MIT
