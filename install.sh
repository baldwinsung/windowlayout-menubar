#!/bin/bash
# install.sh — install or upgrade WindowLayoutMenuBar from a GitHub release.
#
#   One-liner (latest release):
#     curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash
#   Options go after "bash -s --":
#     v1.2.34       install that release instead of the latest
#     --no-login    don't touch Open at Login (default: turn it on)
#   Local files (used by build.sh and the app's "Check for Updates…"):
#     install.sh --zip WindowLayoutMenuBar.zip --sha256 WindowLayoutMenuBar.zip.sha256
#
# Quits the running app, verifies the zip's SHA-256, removes previous copies
# (also under its earlier names: MacWindowLayoutMenuBar),
# installs to /Applications, adds the app to Open at Login and opens it.
# Updates from the app's own menu leave Open at Login as you set it.
# Settings are kept (same bundle ID). To remove the app: uninstall.sh.
# Behind a proxy, export https_proxy first (curl doesn't read the PAC file).
set -euo pipefail

REPO="baldwinsung/windowlayout-menubar"
APP="WindowLayoutMenuBar"
OLD_APPS="MacWindowLayoutMenuBar"   # earlier names of this app
BUNDLE_ID="com.baldwinsung.MacWindowLayoutMenuBar"
DEST="/Applications/$APP.app"

TAG="" ZIP="" SHA="" LOGIN=on
# The app's updater sets OPEN_AS_UID: keep the user's Open at Login choice.
[ -n "${OPEN_AS_UID:-}" ] && LOGIN=keep
while [ $# -gt 0 ]; do
    case "$1" in
        --zip)      ZIP="$2"; shift 2 ;;
        --sha256)   SHA="$2"; shift 2 ;;
        --no-login) LOGIN=never; shift ;;
        v*)         TAG="$1"; shift ;;
        *) echo "usage: install.sh [vX.Y.N] [--no-login] | --zip FILE --sha256 FILE" >&2; exit 2 ;;
    esac
done

[ "$(uname -s)" = Darwin ] || { echo "macOS only" >&2; exit 1; }

# The user who will run the app (root ran us under sudo or the app's admin prompt).
OWNER_UID="${OPEN_AS_UID:-${SUDO_UID:-$(id -u)}}"
as_user() {
    if [ "$(id -u)" -eq 0 ] && [ "$OWNER_UID" != 0 ]; then
        launchctl asuser "$OWNER_UID" sudo -u "#$OWNER_UID" "$@"
    else
        "$@"
    fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -z "$ZIP" ]; then
    if [ -z "$TAG" ]; then
        TAG="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
               | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)" || true
        [ -n "$TAG" ] || { echo "❌ Could not find the latest release" >&2; exit 1; }
    fi
    echo "⬇️  Downloading $APP ${TAG}…"
    BASE="https://github.com/$REPO/releases/download/$TAG"
    curl -fsSL -o "$WORK/$APP.zip" "$BASE/$APP.zip"
    curl -fsSL -o "$WORK/$APP.zip.sha256" "$BASE/$APP.zip.sha256"
    ZIP="$WORK/$APP.zip" SHA="$WORK/$APP.zip.sha256"
fi

echo "🔒 Verifying SHA-256…"
want="$(awk '{print $1}' "$SHA")"
got="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
[ -n "$want" ] && [ "$want" = "$got" ] || { echo "❌ Checksum mismatch ($got != $want)" >&2; exit 1; }

ditto -x -k "$ZIP" "$WORK/unzipped"
NEW="$WORK/unzipped/$APP.app"
[ -d "$NEW" ] || { echo "❌ $APP.app not found in the zip" >&2; exit 1; }

echo "🛑 Quitting $APP if running…"
running=0
for a in $APP $OLD_APPS; do if pgrep -x "$a" >/dev/null 2>&1; then running=1; fi; done
if [ "$running" = 1 ]; then
    as_user osascript -e "with timeout of 5 seconds" -e "quit app id \"$BUNDLE_ID\"" -e "end timeout" >/dev/null 2>&1 || true
    sleep 1
    for a in $APP $OLD_APPS; do pkill -x "$a" 2>/dev/null || true; done
fi

SUDO="" RENAMED=0 PREV=""
[ -d "$DEST" ] && PREV="$DEST"
for a in $OLD_APPS; do
    for p in "/Applications/$a.app" "$HOME/Applications/$a.app"; do
        if [ -d "$p" ]; then RENAMED=1; PREV="${PREV:-$p}"; fi
    done
done
if [ "$(id -u)" -ne 0 ]; then
    for a in "" $APP $OLD_APPS; do
        p="/Applications${a:+/$a.app/Contents}"
        if [ -e "$p" ] && [ ! -w "$p" ]; then SUDO="sudo"; fi
    done
fi

# macOS ties Accessibility to the designated requirement. Releases are signed
# with one fixed certificate, so it normally stays the same and the grant
# carries over (also from a copy under the old name: same bundle ID). Ad-hoc
# builds (cdhash) and a changed signer get a reset. With no old copy (first
# install, or after uninstall.sh) there is nothing to clear, or a grant to keep.
req() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p' || true; }   # empty if unsigned
OLD_REQ=""; [ -n "$PREV" ] && OLD_REQ="$(req "$PREV")"
NEW_REQ="$(req "$NEW")"
RESET_AX=1
if { [ -z "$PREV" ] || [ "$OLD_REQ" = "$NEW_REQ" ]; } && [ -n "$NEW_REQ" ] && ! printf '%s' "$NEW_REQ" | grep -q cdhash; then
    RESET_AX=0
fi

echo "🧹 Removing previous versions…"
for a in $APP $OLD_APPS; do
    if [ -e "/Applications/$a.app" ]; then $SUDO rm -rf "/Applications/$a.app"; fi
    if [ -e "$HOME/Applications/$a.app" ]; then rm -rf "$HOME/Applications/$a.app"; fi
done

echo "📲 Installing to ${DEST}…"
$SUDO ditto "$NEW" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || $SUDO xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
# Hand the bundle to its user, so the next in-app update needs no password.
if [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; then
    ${SUDO:-} chown -R "$OWNER_UID:admin" "$DEST" 2>/dev/null || true
fi

# A changed signer leaves a switch that looks on but doesn't work: clear it so
# macOS asks cleanly. Screen Recording is no longer used: clear any old entry
# so it drops out of System Settings.
if [ "$RESET_AX" = 1 ]; then
    as_user tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
fi
as_user tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true

# Only the app itself can add its login item, so ask it to (it exits right
# after). Older releases don't know the option and would just start: stop
# waiting after 15 seconds.
login_item() {
    as_user "$DEST/Contents/MacOS/$APP" --login-item "$1" </dev/null >/dev/null 2>&1 &
    local pid=$! i
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        kill -0 "$pid" 2>/dev/null || break
        sleep 1
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        pkill -x "$APP" 2>/dev/null || true
        return 1
    fi
    wait "$pid"
}
if [ "$RENAMED" = 1 ] && [ "$LOGIN" != never ]; then LOGIN=on; fi
LOGIN_NOTE=""
if [ "$LOGIN" = on ]; then
    echo "🔑 Adding to Open at Login…"
    # Take it off first: an entry left by an old name or a removed copy
    # still counts as on, and would keep its old name.
    login_item off || true
    if login_item on; then LOGIN_NOTE="   Opens at login (change it in the app's menu)."
    else LOGIN_NOTE="   ⚠️ Could not turn on Open at Login: use the app's menu, or System Settings → General → Login Items."; fi
fi

echo "▶️  Launching…"
as_user open "$DEST"

version="$(defaults read "$DEST/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo '?')"
build="$(defaults read "$DEST/Contents/Info" CFBundleVersion 2>/dev/null || echo '?')"
echo "✅ $APP $version ($build) installed."
[ -z "$LOGIN_NOTE" ] || echo "$LOGIN_NOTE"
if [ "$RESET_AX" = 1 ] || [ -z "$PREV" ]; then
    echo "   When macOS asks, turn it on under System Settings → Privacy & Security → Accessibility."
fi
