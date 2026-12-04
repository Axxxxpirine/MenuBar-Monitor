#!/bin/zsh
# Construit l'app, l'installe dans /Applications, la relance et l'ouvre à chaque ouverture de session.
set -euo pipefail
cd "${0:A:h}/.."

scripts/build-app.sh
target="/Applications/MenuBar Monitor.app"
pkill -f "MenuBar Monitor.app/Contents/MacOS/MenuBarMonitor" || true
sleep 1
rm -rf "$target"
ditto "build/MenuBar Monitor.app" "$target"
"$target/Contents/MacOS/MenuBarMonitor" --login-item on
open "$target"
echo "Installée : $target"
