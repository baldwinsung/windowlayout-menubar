<p align="center">
  <img src="screenshots/banner.png" alt="WindowLayoutMenuBar: Save your window layout, get it back when you log in." width="100%">
</p>

<p align="center">
  <a href="https://github.com/baldwinsung/windowlayout-menubar/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/baldwinsung/windowlayout-menubar?color=2ea043"></a>
  <a href="https://github.com/baldwinsung/windowlayout-menubar/actions/workflows/build.yml"><img alt="CI" src="https://github.com/baldwinsung/windowlayout-menubar/actions/workflows/build.yml/badge.svg"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-000000?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-8957e5"></a>
</p>

```bash
curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash
```

A tiny native macOS menu bar app: **save your window layout, and get it back
when you log in.**

- **Save Window Layout** records where every window of every open app is
  (position, size and which Desktop/Space it's on), across **all Spaces**,
  for the displays connected right now.
- **Restore Window Layout** opens any saved app that isn't running and puts
  every window back where it was saved.
- **Restore at Login** (Preferences, on by default) does that automatically
  each time you log in. It needs **Open at Login**, which the app turns on at
  first launch.
- **Restore When Displays Change** (Preferences, on by default) puts your
  windows back when you dock, undock, or open or close the lid, using the
  layout saved for the new display setup. See [Display setups](#display-setups).

The rest of the menu matches [proxy-menubar](https://github.com/baldwinsung/proxy-menubar):
**Preferences → Open at Login**, and **Help → About**, **Check for Updates…** and
**GitHub**. Check for Updates… also runs quietly at launch and retitles the item
**⬆︎ Update to …** when a newer release is out.

**Help → Copy Summary** (⌘C) copies the app's state as text for a chat or a
bug report: versions, permission, displays, saved windows per app and the last
restore. No window titles.


> ⚠️ **Disclaimer:** This software is provided "as is", without warranty of any kind. The author(s) are not liable for any damages or issues arising from the use of this software. Use at your own risk. See [LICENSE](LICENSE) for full details.

> 🤖 **AI Disclosure:** This project was created with assistance from [Claude](https://claude.ai) by Anthropic.

---

<img src="screenshots/windowlayout-menubar.png" width="460" alt="Mock-up of the menu: save, restore and the last save/restore status (made-up values)">

## Install / upgrade

```bash
curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash
```

Downloads the latest [release](https://github.com/baldwinsung/windowlayout-menubar/releases),
checks its SHA-256, quits the running app, installs to `/Applications` and
relaunches. Help → **Check for Updates…** does the same from the menu. Behind
a proxy, `export https_proxy=…` first (curl doesn't read PAC files).

From source (needs Xcode command line tools: `xcode-select --install`):
`git clone https://github.com/baldwinsung/windowlayout-menubar.git && cd windowlayout-menubar && ./build.sh`

Called MacWindowLayoutMenuBar before 2026-12-28; the installer removes the old
copy, and your saved layouts, settings and Accessibility permission carry over.

### Options

The installer adds the app to **Open at Login**; turn it off any time in the
app's menu. Updates from the app's menu keep your choice. To install without
changing Open at Login:

```bash
curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash -s -- --no-login
```

On its very first launch the app also turns on Open at Login itself, because
**Restore at Login** needs it.

### Accessibility permission

Reading other apps' window positions needs **Accessibility** access: System
Settings → Privacy & Security → Accessibility → turn on
**WindowLayoutMenuBar**. The app asks on first launch.

Releases are signed with a fixed self-signed certificate (no Apple
Developer ID). macOS ties the permission to the signature's requirement,
which stays the same from release to release, so updates keep it.
`install.sh` resets it only when the signer changes (once, when moving from
the older ad-hoc-signed builds, up to 1.0 (17)), so you get a clean prompt
instead of a switch that looks on but doesn't work. Builds you make yourself
with `build.sh` are ad-hoc signed and ask again.

### No Screen Recording

Window titles on other Spaces come from the Accessibility API, so the app
doesn't ask for Screen Recording. (Earlier builds, up to 1.0 (16), asked for
it to read titles from macOS's window list; `install.sh` clears that old
entry.)

### How all Spaces are read

The Accessibility API only sees the current Space, so the app reads macOS's
window list (`CGWindowListCopyWindowInfo`, every Space) and asks which Space
each window is on through the private CoreGraphics/SkyLight calls that window
tools such as AltTab and yabai use. They're looked up at run time: if a
future macOS drops them, the app falls back to saving the current Space only.

The window list has no titles without Screen Recording, so titles come from
Accessibility: the current Space's windows directly, and windows on other
Spaces through the same element probe that restore uses (only for apps with
an untitled window, and it stops once it has found them all).

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/uninstall.sh | bash
```

Quits WindowLayoutMenuBar, takes it out of Open at Login and removes it (also copies under
earlier names). Your settings are kept. Add options after `bash -s --`:

| Option | What it does |
|---|---|
| `--purge` | also removes its settings, saved window layouts, caches and permissions |
| `--dry-run` | shows what would be removed, changes nothing |

## How restore works

```mermaid
flowchart LR
  L[Log in] --> O[App opens at login]
  O --> A[Open saved apps<br/>that aren't running]
  A --> P[Pass every 2 s<br/>1 s for a manual restore:<br/>match windows by title,<br/>then by size]
  P --> M[Move + resize via<br/>Accessibility]
  M --> D{Every app's windows<br/>in place?}
  D -- no, before the deadline --> P
  D -- yes, or deadline --> E[Done]
```

| | Manual restore | Restore at login |
|---|---|---|
| Pass every | 1 s | 2 s |
| Stops at the latest | 20 s | 90 s |
| An app is done after its windows are in place for | 1 pass | 2 passes in a row |

- Restore checks again every second or two, and stops as soon as every saved
  window is in place, instead of waiting out fixed passes. If everything is
  already where it belongs, a manual restore finishes in about a second.
- Once an app's windows are in place it is left alone. Windows matched on an
  earlier pass are re-checked directly, without searching the app again.
- Apps that are still opening are skipped until they're ready, so a slow app
  doesn't hold up the others.
- Windows on other Desktops are only searched for while an app still has
  windows missing, and that search stops as soon as it finds them all.
- Windows already in place are left alone, and the menu shows the running
  result, such as "Restored at login 9:02 AM: 8 moved, 2 in place".
- Windows on every Desktop are moved, not just the current one.
- If an app reopens fewer windows than were saved (two Terminal windows saved,
  one reopened), restore opens the rest with the app's own ⌘N *New … Window*
  menu item, once per restore, and places them on a later pass. Apps whose ⌘N
  makes a document rather than a window (TextEdit) are left alone. New windows
  open on the current Desktop.
- **Limit:** macOS doesn't let one app move another app's window to a
  *different* Desktop. A window that reopens on another Desktop gets its saved
  position and size there. macOS normally reopens apps on their previous
  Desktops (System Settings → General → Login Items → *Reopen windows when
  logging back in* helps).
- A manual launch or an update relaunch doesn't restore on its own: only a
  launch within 3 minutes of logging in does.

## Display setups

Each combination of connected displays has its own saved layout. For example,
a MacBook might have three:

| Setup | Displays | How to save it |
|---|---|---|
| Docked, lid closed | 3 external | arrange windows, **Save Window Layout** |
| Docked, lid open | built-in + 3 external | arrange windows, **Save Window Layout** |
| On the go | built-in only | arrange windows, **Save Window Layout** |

Saving in one setup never touches the others. Restore, at login or by hand,
always uses the layout for the displays connected right now.

With **Restore When Displays Change** on, the app watches for display changes:

```mermaid
flowchart LR
  C[Display connected,<br/>disconnected or lid<br/>opened/closed] --> W[Wait until displays<br/>are quiet for 5 s]
  W --> S{Different set<br/>of displays?}
  S -- no --> X[Nothing]
  S -- yes --> L{Layout saved<br/>for this setup?}
  L -- no --> N[Menu: not saved yet<br/>for this one]
  L -- yes --> R[Move open windows<br/>into place]
```

- It only moves windows that are already open. Unlike restore at login, it
  doesn't open apps you've quit or make new windows.
- It waits until macOS has finished rearranging the displays, because opening
  the lid or docking sends several changes in a row.
- A change of resolution or arrangement (System Settings → Displays) counts
  as a new setup, so it needs its own save.

## What gets saved

| | |
|---|---|
| File | `~/Library/Application Support/MacWindowLayoutMenuBar/layouts.json` (plain JSON) |
| Per window | app, bundle ID, window title, position, size, Desktop number (`space`), full-screen flag |
| Per display setup | one layout for each combination of connected displays (resolution and arrangement included); saving again replaces it |
| Skipped | minimized windows, dialogs and panels, hidden helper windows |

No analytics or telemetry. The only network use is the update check against GitHub.

## Build

```bash
./bundle.sh     # → dist/WindowLayoutMenuBar.app (universal; ad-hoc signed unless SIGN_IDENTITY is set)
./build.sh      # bundle + install to /Applications + launch
```

CI (`.github/workflows/build.yml`, macos-latest) builds, test-installs and
publishes release `v<VERSION>.<commit count>` on every push to `main`. It
signs with a fixed self-signed certificate from the Actions secrets
`MACAPPS_SIGNING_P12` and `MACAPPS_SIGNING_P12_PASSWORD` (falls back to
ad-hoc without them, e.g. on forks), so macOS keeps the Accessibility
permission across updates.

## License

MIT. See [LICENSE](LICENSE).
