# 🪟 MacWindowLayoutMenuBar

A tiny native macOS menu bar app with one job: **Save Window Layout**.

Click the icon → **Save Window Layout**. It records where every window of
every open app is (position, size and which Desktop/Space it's on), across
**all Spaces**, for the displays connected right now.
The menu shows how many windows were saved and when.

The rest of the menu matches [proxy-menubar](https://github.com/baldwinsung/proxy-menubar):
**Preferences → Open at Login**, and **Help → About**, **Check for Updates…** and
**GitHub**. Check for Updates… also runs quietly at launch and retitles the item
**⬆︎ Update to …** when a newer release is out.

> ⚠️ **Disclaimer:** This software is provided "as is", without warranty of any kind. The author(s) are not liable for any damages or issues arising from the use of this software. Use at your own risk. See [LICENSE](LICENSE) for full details.

> 🤖 **AI Disclosure:** This project was created with assistance from [Claude](https://claude.ai) by Anthropic.

---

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

### Accessibility permission

Reading other apps' window positions needs **Accessibility** access: System
Settings → Privacy & Security → Accessibility → turn on
**MacWindowLayoutMenuBar**. The app asks on first launch.

Releases are ad-hoc signed (no Apple Developer ID), and macOS ties the
permission to the signature, so each upgrade needs it again. `install.sh`
clears the stale entries so you get clean prompts.

### Screen Recording permission (window titles)

macOS only gives window titles of *other* Spaces to apps with **Screen
Recording** permission, so the app asks for it on first launch too. Turn on
**MacWindowLayoutMenuBar** under System Settings → Privacy & Security →
Screen Recording, then reopen it (macOS applies it after a relaunch). Until
then the menu shows **⚠️ Allow Screen Recording for Window Titles…** with a
**Quit & Reopen** button, and windows on other Spaces are saved untitled.
The app never captures the screen. Like Accessibility, it's needed again
after each upgrade; `install.sh` resets both.

### How all Spaces are read

The Accessibility API only sees the current Space, so the app reads macOS's
window list (`CGWindowListCopyWindowInfo`, every Space) and asks which Space
each window is on through the private CoreGraphics/SkyLight calls that window
tools such as AltTab and yabai use. They're looked up at run time: if a
future macOS drops them, the app falls back to saving the current Space only.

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
./bundle.sh     # → dist/MacWindowLayoutMenuBar.app (universal, ad-hoc signed)
./build.sh      # bundle + install to /Applications + launch
```

CI (`.github/workflows/build.yml`, macos-latest) builds, test-installs and
publishes release `v<VERSION>.<commit count>` on every push to `main`.

## License

MIT. See [LICENSE](LICENSE).
