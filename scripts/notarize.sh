#!/bin/bash
# Notarizes dist/AeroStrip.app, staples the ticket and writes dist/AeroStrip-v<version>.zip.
# Usage: scripts/notarize.sh <version>
# NOTARY_KEY_FILE, NOTARY_KEY_ID, NOTARY_ISSUER_ID: App Store Connect team API key.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$1"
app="dist/AeroStrip.app"
zip="dist/AeroStrip-v$version.zip"
key=(--key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")

rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
result="$(xcrun notarytool submit "$zip" "${key[@]}" --wait --timeout 30m --output-format json)"
echo "$result"
if [[ "$(plutil -extract status raw -o - - <<<"$result")" != "Accepted" ]]; then
    xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$result")" "${key[@]}"
    exit 1
fi
xcrun stapler staple "$app"
spctl --assess --type execute --verbose=2 "$app"
# Archive again: the first zip was made before stapling.
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
echo "Wrote $zip"
