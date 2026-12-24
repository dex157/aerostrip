#!/bin/bash
# Builds a universal dist/AeroStrip.app.
# Usage: scripts/build-app.sh [version]
# CODESIGN_IDENTITY: signing identity. By default it is the certificate from scripts/make-certificate.sh, if there is one.
# Without it the app gets an ad-hoc signature, and macOS forgets its permissions with every build.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-0.0.0}"
certificate="$(security find-identity -p codesigning | awk '/"aerostrip-codesign-certificate"/ && !found { print $2; found = 1 }')"
identity="${CODESIGN_IDENTITY:-${certificate:--}}"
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

codesign --force --options runtime --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"
echo "Built $app $version ($(lipo -archs "$app/Contents/MacOS/AeroStrip"))"
