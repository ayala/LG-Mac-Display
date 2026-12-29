#!/bin/bash
# Run inside the clean build directory created by fork-release.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
plist=Sources/LGMacDisplay/Info.plist
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
out="${1:?supply output directory}"
case "${2:-}" in
    --app-only) mkdir -p "$out" ;;
    "") mkdir -p "$out"; out="$out/v$version"; mkdir "$out" ;;
    *) echo "Expected --app-only or no option" >&2; exit 2 ;;
esac
stage=$(mktemp -d)
trap 'rm -r "$stage"' EXIT
app="$stage/LG Mac Display.app"
contents="$app/Contents"
mkdir -p "$contents"/{MacOS,Frameworks,Resources/Licenses}
cp .build/release/LGMacDisplay "$contents/MacOS/"
cp "$plist" "$contents/"
cp Sources/LGMacDisplay/Resources/{AppIcon.icns,LGOLED.png,lgmac-logo.png} LICENSE "$contents/Resources/"
for dep in .build/checkouts/*; do
    licenses="$contents/Resources/Licenses/$(basename "$dep")"
    mkdir "$licenses"
    cp "$dep"/LICENSE* "$licenses/"
    for note in "$dep"/NOTICE*; do
        if [[ -f "$note" ]]; then cp "$note" "$licenses/"; fi
    done
done
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
libdir="$(dirname "$(xcrun --find swiftc)")/../lib"
linked=$(otool -L "$contents/MacOS/LGMacDisplay")
grep -F '@rpath/Sparkle.framework/' <<<"$linked" >/dev/null
for name in $(grep -o '@rpath/libswift[A-Za-z0-9_]*\.dylib' <<<"$linked" | sort -u); do
    cp "$(find "$libdir" -path "*/macosx/${name#@rpath/}" -print -quit)" "$contents/Frameworks/"
done
./scripts/sign-local.sh "$app"
if [[ "${2:-}" == --app-only ]]; then
    # Local installs use the same signed-feed policy without signing or publishing a release.
    dest="$out/LG Mac Display.app"
    [[ ! -e "$dest" ]] || { echo "Already exists: $dest" >&2; exit 1; }
    ditto "$app" "$dest"
    codesign --verify --strict --deep "$dest"
    exit 0
fi
archive="$stage/LG-Mac-Display-$version-arm64.zip"
ditto -c -k --norsrc --keepParent "$app" "$archive"
./scripts/generate-appcast.sh "$archive"
cp "$archive" "$stage/appcast.xml" "$out/"
echo "Local review only: $out"
