#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
"$(dirname "$0")/make-icon.sh"
APP="dist/Dufs Monitor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/DufsMonitor "$APP/Contents/MacOS/DufsMonitor"
cp packaging/Info.plist "$APP/Contents/Info.plist"
cp packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
