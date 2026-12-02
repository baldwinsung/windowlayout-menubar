# 🪟 MacWindowLayoutMenuBar

A lightweight native macOS menu bar app that **keeps windows in their place**.
It stores where your windows are for each combination of displays, then
puts them back when that combination returns: dock the laptop at your desk
and every window goes back where it was on the external monitors.

> ⚠️ **Disclaimer:** This software is provided "as is", without warranty of any kind. The author(s) are not liable for any damages or issues arising from the use of this software. Use at your own risk. See [LICENSE](LICENSE) for full details.

> 🤖 **AI Disclosure:** This project was created with assistance from [Claude](https://claude.ai) by Anthropic.

---

## Install / upgrade

The repository is **private** for now, so the public one-liner doesn't work
yet. Use one of these:

```bash
# With the GitHub CLI logged in (gh auth login):
gh api repos/baldwinsung/windowlayout-menubar/contents/install.sh --jq .content | base64 -D | bash

# From source (needs Xcode command line tools: xcode-select --install):
git clone git@github.com:baldwinsung/windowlayout-menubar.git && cd windowlayout-menubar && ./build.sh
```

Once the repo is public:

```bash
curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash
```

`install.sh` downloads the latest [release](https://github.com/baldwinsung/windowlayout-menubar/releases),
checks its SHA-256, quits the running app, installs to `/Applications` and
relaunches. Help → **Check for Updates…** does the same from the menu (public
repo only). Behind a proxy, `export https_proxy=…` first.

### Accessibility permission

macOS only lets an app move other apps' windows with **Accessibility**
access: System Settings → Privacy & Security → Accessibility → turn on
**MacWindowLayoutMenuBar**. The app asks on first launch, and the menu shows
**⚠️ Allow Accessibility Access…** until it is granted.

Releases are ad-hoc signed (no Apple Developer ID), and macOS ties the
permission to the signature, which changes with every build. So **every
upgrade needs the permission again**. `install.sh` clears the stale entry
(`tccutil reset Accessibility`) so you get a clean prompt rather than a
switch that looks on but does nothing.

**Versions:** `1.0 (12)` = `VERSION` file + build number (git commit count).
Every push to `main` that builds publishes release `v1.0.12`.

## Features

- **Native Swift**: no dependencies, no Electron. Universal (Apple silicon + Intel), macOS 13+.
- **A layout per display setup.** A setup is the exact set of connected
  displays with their resolutions and arrangement. Each setup keeps its own
  stored windows, and the menu shows which one is active now.
- **Store**
  - **Store Windows for All Applications** (⌃⌥⌘S)
  - **Store All Windows for _App_**: only the app you were using
  - **Store Active Window**: only its focused window
- **Restore Windows** (⌃⌥⌘R), or only the active app's windows.
- **Automatic restore** (Preferences, both on by default):
  - **When displays change**: a display connects or disconnects, or changes
    resolution or arrangement. It waits 2.5 s for macOS to finish moving
    windows, then restores the new setup's layout if one is stored.
  - **When apps launch**: tries at 1, 2.5, 5 and 8 s after launch, as
    windows appear.
- **Window matching**: stored windows are matched to open ones of the same
  app by exact title first. The rest are matched by closest size, because
  macOS reorders windows on every focus change and sizes rarely change.
  Browser windows whose titles follow the current tab fall back to size.
- **Stored Layouts** submenu: every stored setup, its apps and windows
  (title, size, position). Forget one app's windows or a whole layout.
- **Global hot keys** ⌃⌥⌘S / ⌃⌥⌘R (Preferences toggle). They use Carbon
  `RegisterEventHotKey`, which needs no extra permission. A ✓ flashes by
  the icon.
- **Open at Login**, **About**, **Check for Updates…** (same pattern as
  [proxy-menubar](https://github.com/baldwinsung/proxy-menubar)).

### Limits

- Can't move windows between Spaces. It stores and restores the windows it
  can see.
- Skips full-screen and minimized windows.
- A few apps ignore Accessibility moves. They are counted as "refused" in
  the menu's **Last:** line.

## Where things live

| What | Where |
|---|---|
| App | `/Applications/MacWindowLayoutMenuBar.app` |
| Stored layouts (plain JSON: back up, edit, or delete to start over) | `~/Library/Application Support/MacWindowLayoutMenuBar/layouts.json` |
| Preferences | `defaults read com.baldwinsung.MacWindowLayoutMenuBar` |

```mermaid
flowchart LR
  D[Display connected / disconnected] -->|2.5 s settle| K{Setup changed?}
  K -- no --> X[ignore]
  K -- yes --> L{Layout stored<br/>for new setup?}
  L -- no --> X
  L -- yes --> R[Match windows:<br/>title, then size] --> M[Move + resize via<br/>Accessibility API]
  A[App launched] -->|1–8 s retries| R
```

## Privacy

No analytics or telemetry. Layouts (app names, window titles, positions) stay
on this Mac. The only network use is the update check against GitHub.

## Build

```bash
./bundle.sh     # → dist/MacWindowLayoutMenuBar.app (universal, ad-hoc signed)
./build.sh      # bundle + install to /Applications + launch
```

CI (`.github/workflows/build.yml`, macos-latest) builds, test-installs and
publishes a release on every push to `main`. It's the only way to compile
this from a Linux box.

## License

MIT. See [LICENSE](LICENSE).
