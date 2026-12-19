# MWM (MacOS Window Manager)

A lightweight, native window manager & app launcher for macOS written in Swift, built to replace a Hammerspoon script.

MWM is an optimized compiled binary that interacts directly with the Carbon and Accessibility APIs for instant app launching and window manipulation, and lives in your top menu bar for quick configuration.

## Installation

```console
$ make
$ make install
```

This will:

1. Compile the `mwm` binary with release optimizations (`-O -whole-module-optimization`).
2. Copy the binary to `/usr/local/bin/mwm`.
3. Load `com.user.mwm.plist` as a LaunchAgent for persistence across reboots.

> **Accessibility permission note:** Recompiling changes the unsigned binary's code hash. If window resizing stops working after `make install` (or the menu bar shows **Grant Accessibility Access…**), open **System Settings → Privacy & Security → Accessibility**, remove (`-`) the old `mwm` entry, re-add (`+`) `/usr/local/bin/mwm`, and run `make restart`.

## Menu Bar & Configuration

MWM adds a minimal icon to the macOS menu bar that reflects your current layout (`square` for Fullscreen, `square.split.2x1` for Split Pane):

- **Quick-switch apps** for any shortcut slot directly from the menu bar (detected web browsers such as Firefox, Safari, and Chrome appear at the top of browser slots, alongside running apps, a lazy-loaded **All Applications** list, and a **Choose App…** file picker).
- **Layout & Navigation**: switch between Fullscreen and Split Pane, pick or swap **Split Pane Apps**, open **Switch Buffer… (`⌃⌘B`)**, or jump to **Other Window (`⌃⌘O`)**.
- **Popup Mode**: toggle centered hide/show behavior per slot.
- **Settings… (`⌘,`)**: native settings window to add/remove app shortcuts, rebind keys, toggle popup mode, and configure Split Pane pairing.

All settings are stored in `~/.config/mwm/config.json` (respecting `$XDG_CONFIG_HOME`) and can also be edited directly and reloaded from the menu bar without restarting `mwm`.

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
      "bundleID": "org.mozilla.firefox",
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

App shortcuts are configurable from the menu bar, Settings window, or `config.json` (keys `B`, `E`, `F`, `O`, and `W` are reserved for built-in actions):

| Key | Slot     | Default App | Special Behavior         |
|-----|----------|-------------|--------------------------|
| J   | Editor   | Emacs       | Respects layout mode     |
| K   | Browser  | Firefox     | Respects layout mode     |
| M   | Messages | Messages    | Toggle hide/show (popup) |

### Window Management & Navigation (Built-in)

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

### Buffer Switcher (`⌃⌘B`)

Pressing `⌃⌘B` opens a minimal, bottom-anchored minibuffer listing running apps in most-recently-used order (with your **previous app pre-selected**, so `⌃⌘B` followed by `RET` immediately switches back) as well as any non-running configured app slots.

- **Filter**: type to fuzzy-match by app name or slot label (e.g. `br` → Browser).
- **Navigate**: `C-n` / `↓` / `Tab` (next), `C-p` / `↑` / `Shift+Tab` (previous).
- **Accept**: `RET` / `C-m` / `C-j` (or click).
- **Cancel**: `C-g` / `Esc` / `⌃⌘B` (restores focus to the previous app).

### Popup Apps

For apps with **Popup Mode** enabled (such as Messages): if the app is already focused, pressing its hotkey will hide it; if it's being focused, MWM automatically centers it at 62% of the screen.
