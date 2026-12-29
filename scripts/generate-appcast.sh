#!/bin/bash
# Sign one local fork archive. No network upload or private key export.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=https://github.com/ayala/LG-Mac-Display
account=github.ayala.LGTVMenuBar
plist=Sources/LGMacDisplay/Info.plist
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
tools=.build/artifacts/sparkle/Sparkle/bin
archive=${1:-"release/LG-Mac-Display-$version-universal.dmg"}
out=$(dirname "$archive")
[[ -f "$archive" && "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
[[ "$(plutil -extract SUFeedURL raw "$plist")" == "$repo/releases/latest/download/appcast.xml" ]]
[[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$("$tools/generate_keys" --account "$account" -p)" ]]
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
cp "$archive" "$work/"
"$tools/generate_appcast" --account "$account" --link "$repo" \
    --download-url-prefix "$repo/releases/download/v$version/" \
    --full-release-notes-url "$repo/releases/tag/v$version" \
    --maximum-versions 1 -o "$work/appcast.xml" "$work"
"$tools/sign_update" --account "$account" --verify "$work/appcast.xml"
swift scripts/verify-update.swift "$plist" "$work/appcast.xml" "$archive"
cp "$work/appcast.xml" "$out/appcast.xml"
