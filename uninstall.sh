#!/bin/bash
# uninstall.sh — remove WindowLayoutMenuBar from this Mac.
#
#   Remove the app and its login item, keep its settings:
#     curl -fsSL https://raw.githubusercontent.com/baldwinsung/windowlayout-menubar/main/uninstall.sh | bash
#   Options go after "bash -s --":
#     --purge       also remove its settings, saved window layouts, caches and permissions
#     -n, --dry-run show what would be removed, change nothing
#
# Also removes copies under the app's earlier names, in /Applications and
# ~/Applications. Asks for your password only if a copy isn't yours.
set -euo pipefail

APP="WindowLayoutMenuBar"
OLD_APPS="MacWindowLayoutMenuBar"   # earlier names of this app
BUNDLE_ID="com.baldwinsung.MacWindowLayoutMenuBar"
SETTINGS_IDS="com.baldwinsung.MacWindowLayoutMenuBar"
DATA_DIR="$HOME/Library/Application Support/MacWindowLayoutMenuBar"

PURGE=0 DRY=0
while [ $# -gt 0 ]; do
    case "$1" in
        --purge)      PURGE=1; shift ;;
        -n|--dry-run) DRY=1; shift ;;
        *) echo "usage: uninstall.sh [--purge] [--dry-run]" >&2; exit 2 ;;
    esac
done

[ "$(uname -s)" = Darwin ] || { echo "macOS only" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || { echo "Run this as yourself, not with sudo: the login item and settings are per user." >&2; exit 1; }

run() { if [ "$DRY" = 1 ]; then echo "   would run: $*"; else "$@"; fi; }

running=0
for a in $APP $OLD_APPS; do if pgrep -x "$a" >/dev/null 2>&1; then running=1; fi; done
if [ "$running" = 1 ]; then
    echo "🛑 Quitting ${APP}…"
    run osascript -e "with timeout of 5 seconds" -e "quit app id \"$BUNDLE_ID\"" -e "end timeout" >/dev/null 2>&1 || true
    [ "$DRY" = 1 ] || sleep 1
    for a in $APP $OLD_APPS; do
        if pgrep -x "$a" >/dev/null 2>&1; then run pkill -x "$a" || true; fi
    done
fi

# Only the app itself can remove its login item, so ask it to before deleting
# it. Releases from before this option would just start: stop after 15 seconds.
LOGIN_OFF=0
BIN="/Applications/$APP.app/Contents/MacOS/$APP"
if [ -x "$BIN" ]; then
    echo "🔑 Removing from Open at Login…"
    if [ "$DRY" = 1 ]; then
        echo "   would run: $BIN --login-item off"
        LOGIN_OFF=1
    else
        "$BIN" --login-item off </dev/null >/dev/null 2>&1 &
        pid=$!
        for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
        done
        if kill -0 "$pid" 2>/dev/null; then kill "$pid" 2>/dev/null || true
        elif wait "$pid"; then LOGIN_OFF=1; fi
    fi
fi

FOUND=0
for a in $APP $OLD_APPS; do
    for p in "/Applications/$a.app" "$HOME/Applications/$a.app"; do
        [ -e "$p" ] || continue
        FOUND=1
        echo "🧹 Removing $p"
        if [ -w "$(dirname "$p")" ] && [ -w "$p/Contents" ]; then run rm -rf "$p"; else run sudo rm -rf "$p"; fi
    done
done

if [ "$PURGE" = 1 ]; then
    echo "🗑  Removing settings, caches and permissions…"
    for id in $SETTINGS_IDS; do
        if defaults read "$id" >/dev/null 2>&1; then run defaults delete "$id" || true; fi
        for p in "$HOME/Library/Preferences/$id.plist" "$HOME/Library/Caches/$id" \
                 "$HOME/Library/HTTPStorages/$id" "$HOME/Library/Saved Application State/$id.savedState"; do
            if [ -e "$p" ]; then run rm -rf "$p"; fi
        done
    done
    if [ -n "$DATA_DIR" ] && [ -d "$DATA_DIR" ]; then run rm -rf "$DATA_DIR"; fi
    if [ "$DRY" = 1 ]; then echo "   would run: tccutil reset All $BUNDLE_ID"
    else tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true; fi
fi

if [ "$DRY" = 1 ]; then echo "✅ Dry run: nothing was changed."; exit 0; fi
if [ "$FOUND" = 1 ]; then echo "✅ $APP removed."; else echo "✅ $APP was not installed."; fi
if [ "$FOUND" = 1 ] && [ "$LOGIN_OFF" = 0 ]; then
    echo "   If it is still listed in System Settings → General → Login Items, remove it there."
fi
[ "$PURGE" = 1 ] || echo "   Its settings were kept. To remove them too, run this again with --purge."
