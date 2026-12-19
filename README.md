# MWM (MacOS Window Manager)

A lightweight, native window manager & app launcher for macOS written in Swift, built to replace a Hammerspoon script.

MWM is a compiled binary that interacts directly with the Carbon and Accessibility APIs for app launching and window manipulation, and lives in your top menu bar for quick configuration.

## Installation

```console
$ make
$ make install
```

This will:

1. Compile the `mwm` binary.
2. Move the binary to `/usr/local/bin/`.
3. Load `com.user.mwm.plist` as a LaunchAgent for persistence across reboots.

## Menu Bar & Configuration

MWM adds an icon to the macOS menu bar (reflecting whether you are in Fullscreen or Split Pane mode):

- **Quick-switch apps** for any shortcut slot directly from the menu bar (detected web browsers such as Glide, Firefox, and Safari appear right at the top of browser slots, alongside running apps, all installed apps, and a "Choose App…" file picker).
- **Change Split Pane pairing** (`Left` / `Right` panes and `Swap`) or toggle **Popup Mode** right from the dropdown.
- Open **Settings… (`⌘,`)** for a native settings window to add/remove app shortcuts, rebind shortcut keys, toggle popup mode, and configure Split Pane pairing.

All settings are stored in `~/.config/mwm/config.json` (respecting `$XDG_CONFIG_HOME`) and can also be edited directly and reloaded from the menu bar.

Example `~/.config/mwm/config.json`:

```json
{
  "appSlots": [
    {
      "bundleID": "org.gnu.Emacs",
      "id": "editor",
      "isPopup": false,
      "key": "J",
      "name": "Editor"
    },
    {
      "bundleID": "app.glide-browser.glide",
      "id": "browser",
      "isPopup": false,
      "key": "K",
      "name": "Browser"
    },
    {
      "bundleID": "com.apple.MobileSMS",
      "id": "messages",
      "isPopup": true,
      "key": "M",
      "name": "Messages"
    }
  ],
  "splitPane": {
    "leftSlotID": "editor",
    "rightSlotID": "browser"
  }
}
```

## Keybindings

All hotkeys use the Hyper Key combination: **Control + Command (`⌃⌘`)**.

### Application Launch & Focus (Default)

App shortcuts are configurable from the menu bar, Settings window, or `config.json`:

| Key | Slot     | Default App | Special Behavior         |
|-----|----------|-------------|--------------------------|
| J   | Editor   | Emacs       | Respects layout mode     |
| K   | Browser  | Firefox     | Respects layout mode     |
| M   | Messages | Messages    | Toggle hide/show (popup) |

### Window Management (Built-in)

| Key   | Action                                                                  |
|-------|-------------------------------------------------------------------------|
| B     | Switch Buffer — Emacs-style minibuffer (`C-n`/`C-p`/`C-g`/`RET`)        |
| O     | Other Window — toggle between last two apps (or left/right split panes) |
| Left  | Snap focused window to the Left Half                                    |
| Right | Snap focused window to the Right Half                                   |
| Up    | Maximize focused window                                                 |
| Down  | Center focused window (62% size)                                        |
| W     | Terminate frontmost app                                                 |

### Layout Modes (Built-in)

| Key | Mode       | Description                                                                                     |
|-----|------------|-------------------------------------------------------------------------------------------------|
| F   | Fullscreen | Sets global state to Fullscreen; maximizes current window.                                      |
| E   | Split Pane | Automatically tiles the two configured Split Pane apps 50/50. Press again to swap their sides.  |

### Popup Apps

For apps with **Popup Mode** enabled (such as Messages): if the app is already focused, pressing its hotkey will hide it; if it's being focused, MWM automatically centers it.
