#!/bin/bash
# Prints the Homebrew cask for a release archive.
# Usage: scripts/render-cask.sh <version> <zip>
set -euo pipefail
version="$1"
sha="$(shasum -a 256 "$2" | cut -d ' ' -f 1)"
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$sha/" "$(dirname "$0")/../packaging/aerostrip.rb"
