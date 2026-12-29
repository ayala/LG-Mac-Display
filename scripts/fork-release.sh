#!/bin/bash
# Build the Apple silicon fork locally without uploading or installing anything.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
git diff --quiet HEAD -- Sources Tests Package.swift Package.resolved scripts LICENSE || {
    echo "Commit the reviewed release inputs before packaging." >&2; exit 1;
}
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
git archive HEAD Sources Tests scripts Package.swift Package.resolved LICENSE | tar -x -C "$work"
cd "$work"
# Command Line Tools 27 lacks the SwiftUI State macro. Select its existing
# property wrapper explicitly in the isolated build copy.
find Sources -name '*.swift' -exec perl -pi -e 's/\@State\b/\@PropertyState/g' {} +
printf 'import SwiftUI\ntypealias PropertyState<Value> = SwiftUI.State<Value>\n' > Sources/LGMacDisplay/Views/PropertyState.swift
source scripts/macos-sdk.sh
swift build "${sdk_args[@]}" -c release --arch arm64 --force-resolved-versions
verify_macos_sdk .build/release/LGMacDisplay
./scripts/package-fork.sh "$root/release"
