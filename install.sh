#!/bin/bash
# install.sh — install or upgrade MacWindowLayoutMenuBar from a GitHub release.
#
#   One-liner (latest release):
#     curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/install.sh | bash
#   A specific release:   ... | bash -s -- v1.0.12
#   Local files (used by build.sh):
#     install.sh --zip MacWindowLayoutMenuBar.zip --sha256 MacWindowLayoutMenuBar.zip.sha256
#
# Quits the running app, removes previous copies, verifies the zip's SHA-256,
# installs to /Applications and relaunches. The Accessibility permission is
# kept when the new build has the same signer; it's reset (so macOS asks
# again cleanly) only when the signature's requirement changes. Stored layouts in
# ~/Library/Application Support/MacWindowLayoutMenuBar are kept.
# Behind a proxy, export https_proxy first (curl doesn't read the PAC file).
set -euo pipefail

REPO="baldwinsung/windowlayout-menubar"
APP="MacWindowLayoutMenuBar"
BUNDLE_ID="com.baldwinsung.MacWindowLayoutMenuBar"
DEST="/Applications/$APP.app"

TAG="" ZIP="" SHA=""
while [ $# -gt 0 ]; do
    case "$1" in
        --zip)    ZIP="$2"; shift 2 ;;
        --sha256) SHA="$2"; shift 2 ;;
        v*)       TAG="$1"; shift ;;
        *) echo "usage: install.sh [vX.Y.N] | --zip FILE --sha256 FILE" >&2; exit 2 ;;
    esac
done

[ "$(uname -s)" = Darwin ] || { echo "macOS only" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -z "$ZIP" ]; then
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
        # Works for a private repo too.
        echo "⬇️  Downloading $APP ${TAG:-latest} with gh…"
        gh release download ${TAG:+"$TAG"} -R "$REPO" -D "$WORK" -p "$APP.zip" -p "$APP.zip.sha256"
    else
        if [ -z "$TAG" ]; then
            TAG="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
                   | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)" || true
            [ -n "$TAG" ] || { echo "❌ No public release found (private repo? install gh and run gh auth login)" >&2; exit 1; }
        fi
        echo "⬇️  Downloading $APP ${TAG}…"
        BASE="https://github.com/$REPO/releases/download/$TAG"
        curl -fsSL -o "$WORK/$APP.zip" "$BASE/$APP.zip"
        curl -fsSL -o "$WORK/$APP.zip.sha256" "$BASE/$APP.zip.sha256"
    fi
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
osascript -e "with timeout of 5 seconds" -e "quit app \"$APP\"" -e "end timeout" >/dev/null 2>&1 || true
sleep 1
pkill -x "$APP" 2>/dev/null || true

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    for p in /Applications "$DEST/Contents"; do
        if [ -e "$p" ] && [ ! -w "$p" ]; then SUDO="sudo"; fi
    done
fi

# macOS ties Accessibility to the designated requirement. Releases are signed
# with one fixed certificate, so it normally stays the same and the grant
# carries over. Ad-hoc builds (cdhash) and a first install get a reset.
req() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'; }
OLD_REQ=""; [ -d "$DEST" ] && OLD_REQ="$(req "$DEST")"
NEW_REQ="$(req "$NEW")"
RESET_AX=1
if [ -n "$OLD_REQ" ] && [ "$OLD_REQ" = "$NEW_REQ" ] && ! printf '%s' "$NEW_REQ" | grep -q cdhash; then
    RESET_AX=0
fi

echo "🧹 Removing previous versions…"
if [ -e "$DEST" ]; then $SUDO rm -rf "$DEST"; fi
if [ -e "$HOME/Applications/$APP.app" ]; then rm -rf "$HOME/Applications/$APP.app"; fi

echo "📲 Installing to ${DEST}…"
$SUDO ditto "$NEW" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || $SUDO xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

OWNER_UID="${OPEN_AS_UID:-${SUDO_UID:-$(id -u)}}"
if [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; then
    ${SUDO:-} chown -R "$OWNER_UID:admin" "$DEST" 2>/dev/null || true
fi

# A changed signer leaves a switch that looks on but doesn't work: clear it so
# macOS asks cleanly. Screen Recording is no longer used: clear any old entry
# so it drops out of System Settings.
if [ "$RESET_AX" = 1 ]; then
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
fi
tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "▶️  Launching…"
if [ "$(id -u)" -eq 0 ] && [ "$OWNER_UID" != 0 ]; then
    launchctl asuser "$OWNER_UID" sudo -u "#$OWNER_UID" open "$DEST"
else
    open "$DEST"
fi

version="$(defaults read "$DEST/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo '?')"
build="$(defaults read "$DEST/Contents/Info" CFBundleVersion 2>/dev/null || echo '?')"
echo "✅ $APP $version ($build) installed."
if [ "$RESET_AX" = 1 ]; then
    echo "   When macOS asks, turn it on under System Settings → Privacy & Security → Accessibility."
fi
