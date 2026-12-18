#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SOURCE="packaging/AppIcon.jpg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
swift "$PWD/scripts/make-icon.swift" "$PWD/$SOURCE" "$ICONSET"
iconutil -c icns "$ICONSET" -o packaging/AppIcon.icns
echo "Wrote packaging/AppIcon.icns"
