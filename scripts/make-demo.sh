#!/bin/bash
# Renders the pictures of README.md to docs/demo with the drawing code of the app. The windows in them are drawn, too,
# so nothing on your screen gets into a picture. Needs Metal.
# Usage: scripts/make-demo.sh [demo.gif cards.png ...]
set -euo pipefail
cd "$(dirname "$0")/.."

build=".build/demo"
mkdir -p "$build" docs/demo

find Sources/StripCore -name '*.swift' -print0 | xargs -0 swiftc -O -wmo -swift-version 6 -parse-as-library -package-name aerostrip \
    -module-name StripCore -emit-module -emit-module-path "$build/StripCore.swiftmodule" -emit-library -static -o "$build/libStripCore.a"
# One module with the app, without its entry point.
find Sources/AeroStrip scripts/demo -name '*.swift' ! -name AeroStripApp.swift -print0 | xargs -0 swiftc -O -wmo -swift-version 5 \
    -package-name aerostrip -module-name AeroStrip -I "$build" -L "$build" -lStripCore -o "$build/make-demo"

pictures=("$@")
[[ $# -gt 0 ]] || pictures=(demo.gif carry.gif align.gif damping.gif cards.png edge.png perspective.png shrink.png)
printf '%s\n' "${pictures[@]}" | xargs -P 4 -n 1 "$build/make-demo" docs/demo
