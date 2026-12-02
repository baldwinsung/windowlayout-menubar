# 🪟 MacWindowLayoutMenuBar

A tiny native macOS menu bar app with one job: **Save Window Layout**.

Click the icon → **Save Window Layout**. It records where every window of
every open app is (position and size), for the displays connected right now.
The menu shows how many windows were saved and when.

The rest of the menu matches [proxy-menubar](https://github.com/baldwinsung/proxy-menubar):
**Preferences → Open at Login**, and **Help → About**, **Check for Updates…** and
**GitHub**. Check for Updates… also runs quietly at launch and retitles the item
**⬆︎ Update to …** when a newer release is out (public repo only).

> ⚠️ **Disclaimer:** This software is provided "as is", without warranty of any kind. The author(s) are not liable for any damages or issues arising from the use of this software. Use at your own risk. See [LICENSE](LICENSE) for full details.

> 🤖 **AI Disclosure:** This project was created with assistance from [Claude](https://claude.ai) by Anthropic.

---

## Install

The repository is **private** for now:

```bash
# With the GitHub CLI logged in (gh auth login):
gh api repos/baldwinsung/windowlayout-menubar/contents/install.sh --jq .content | base64 -D | bash

# Or from source (needs Xcode command line tools: xcode-select --install):
git clone git@github.com:baldwinsung/windowlayout-menubar.git && cd windowlayout-menubar && ./build.sh
```

Once public: `curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash`

### Accessibility permission

Reading other apps' window positions needs **Accessibility** access: System
Settings → Privacy & Security → Accessibility → turn on
**MacWindowLayoutMenuBar**. The app asks on first launch.

Releases are ad-hoc signed (no Apple Developer ID), and macOS ties the
permission to the signature, so each upgrade needs it again. `install.sh`
clears the stale entry so you get a clean prompt.

## What gets saved

| | |
|---|---|
| File | `~/Library/Application Support/MacWindowLayoutMenuBar/layouts.json` (plain JSON) |
| Per window | app, bundle ID, window title, position, size |
| Per display setup | one layout for each combination of connected displays (resolution and arrangement included); saving again replaces it |
| Skipped | minimized and full-screen windows, windows on other Spaces |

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
