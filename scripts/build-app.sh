#!/bin/zsh
# Assemble « build/MenuBar Monitor.app » (arm64, signature ad hoc, pour ce Mac).
set -euo pipefail
cd "${0:A:h}/.."

app="build/MenuBar Monitor.app"
swift build -c release --product MenuBarMonitor
binary="$(swift build -c release --product MenuBarMonitor --show-bin-path)/MenuBarMonitor"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/MenuBarMonitor"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "OK : $PWD/$app"
