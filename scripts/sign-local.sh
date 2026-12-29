#!/bin/bash
# Pin the public certificate in user configuration. A name match alone could
# silently choose a replacement key, invalidating existing macOS approvals.
set -euo pipefail
app="${1:?supply app bundle}"
pin="$HOME/Library/Application Support/LG Mac Display/signing.sha1"
if [[ ! -r "$pin" ]] || ! identity=$(cat "$pin") || [[ ! "$identity" =~ ^[0-9a-fA-F]{40}$ ]]; then
    echo "Missing or invalid local signing fingerprint at $pin. See docs/RELEASING.md." >&2
    exit 1
fi
# Keep the vendor signatures on Sparkle and its helpers intact.
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
codesign --verify -R="identifier \"com.thesammykins.lgtvmenubar\" and certificate leaf = H\"$identity\"" "$app"
