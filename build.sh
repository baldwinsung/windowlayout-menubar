#!/bin/bash
# build.sh — build WindowLayoutMenuBar from source and install to /Applications.
# Needs the Xcode command line tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"
./bundle.sh
ditto -c -k --keepParent dist/WindowLayoutMenuBar.app dist/WindowLayoutMenuBar.zip
shasum -a 256 dist/WindowLayoutMenuBar.zip > dist/WindowLayoutMenuBar.zip.sha256
./install.sh --zip dist/WindowLayoutMenuBar.zip --sha256 dist/WindowLayoutMenuBar.zip.sha256
