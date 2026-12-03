#!/bin/bash
# bundle.sh — build MacWindowLayoutMenuBar.app (universal with full Xcode) into dist/.
# Signed with $SIGN_IDENTITY (CI: the fixed self-signed certificate, so macOS
# keeps the Accessibility grant across updates), else ad-hoc.
# Used by build.sh (local install) and by CI (.github/workflows/build.yml).
#   ./bundle.sh            version from VERSION, build number = git commit count
set -euo pipefail
cd "$(dirname "$0")"

APP="MacWindowLayoutMenuBar"
BUNDLE_ID="com.baldwinsung.MacWindowLayoutMenuBar"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 0)}"

echo "🔨 Building $APP $VERSION ($BUILD)…"
# Universal needs full Xcode; with only the command line tools, build for this Mac.
ARCHS=(--arch arm64 --arch x86_64)
case "$(xcode-select -p 2>/dev/null)" in *CommandLineTools*) ARCHS=() ;; esac
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/$APP"
[ -f "$BIN" ] || { echo "❌ binary not found at $BIN" >&2; exit 1; }

OUT="dist/$APP.app"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/$APP"

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>               <string>$APP</string>
    <key>CFBundleDisplayName</key>        <string>$APP</string>
    <key>CFBundleIdentifier</key>         <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>         <string>$APP</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>$VERSION</string>
    <key>CFBundleVersion</key>            <string>$BUILD</string>
    <key>LSMinimumSystemVersion</key>     <string>13.0</string>
    <key>LSUIElement</key>                <true/>
    <key>NSHighResolutionCapable</key>    <true/>
    <key>NSHumanReadableCopyright</key>   <string>© 2026 Baldwin Sung. MIT License.</string>
</dict>
</plist>
PLIST

codesign --force --sign "${SIGN_IDENTITY:--}" --identifier "$BUNDLE_ID" "$OUT"
codesign --verify --strict "$OUT"
echo "✅ $OUT"
