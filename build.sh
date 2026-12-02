#!/bin/bash
# build.sh — build MacWindowLayoutMenuBar from source and install to /Applications.
# Needs the Xcode command line tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"
./bundle.sh
ditto -c -k --keepParent dist/MacWindowLayoutMenuBar.app dist/MacWindowLayoutMenuBar.zip
shasum -a 256 dist/MacWindowLayoutMenuBar.zip > dist/MacWindowLayoutMenuBar.zip.sha256
./install.sh --zip dist/MacWindowLayoutMenuBar.zip --sha256 dist/MacWindowLayoutMenuBar.zip.sha256
