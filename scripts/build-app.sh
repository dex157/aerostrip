#!/bin/bash
# Builds a universal dist/AeroStrip.app.
# Usage: scripts/build-app.sh [version]
# CODESIGN_IDENTITY: signing identity; without it the app gets an ad-hoc signature for local use.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-0.0.0}"
identity="${CODESIGN_IDENTITY:--}"
app="dist/AeroStrip.app"
# A separate build directory, so packaging does not replace a binary running from .build/release.
build=(swift build -c release --product AeroStrip --arch arm64 --arch x86_64 --scratch-path .build/app)

"${build[@]}"
binary="$("${build[@]}" --show-bin-path)/AeroStrip"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/AeroStrip"
cp packaging/AppIcon.icns "$app/Contents/Resources/"
cp packaging/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

if [[ "$identity" == "-" ]]; then
    codesign --force --options runtime --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict --verbose=2 "$app"
echo "Built $app $version ($(lipo -archs "$app/Contents/MacOS/AeroStrip"))"
