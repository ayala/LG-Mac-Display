# LG Mac Display releases

This fork uses only [ayala/LG-Mac-Display](https://github.com/ayala/LG-Mac-Display). It does
not merge upstream or publish on push. The manual workflow runs checks with read access.
Use an explicit fork remote. Never push local machine history to a public branch.

1. Review the changes, attribution, commit identity, screenshots and configuration fixtures.
   Increment both versions in `Sources/LGMacDisplay/Info.plist` and update the changelog.
   Keep the bundle identifier, feed URL and public key stable.
2. Test the reviewed tree. On the signing Mac, run `./scripts/fork-release.sh` from
   the reviewed commit. It archives tracked build inputs, builds arm64 with SSH and Sparkle,
   packages the app and license notices, and signs with the existing login Keychain account
   `github.ayala.LGTVMenuBar`. Keep the private key in Keychain. Do not generate a replacement
   for routine releases or put credentials in GitHub. Other Macs can build the app without
   release signing access.
3. Review the ZIP and appcast in `release/v<display-version>/`. Verify the local code signature and the Sparkle signatures separately.
   The local certificate does not provide Apple notarization. Sparkle requires a signed feed and verifies archives
   before extraction. Never edit generated XML or repackage signed archives.
4. Create a draft GitHub Release tagged `v<display-version>` at that exact reviewed fork commit.
   Attach only the ZIP and `appcast.xml`. Check the asset names, then publish as latest
   stable. Never replace an already published version with different bytes.
5. Download the latest feed and its versioned archive into an empty directory. Run
   `swift scripts/verify-update.swift Sources/LGMacDisplay/Info.plist /path/to/appcast.xml /path/to/LG-Mac-Display-X.Y.Z-arm64.zip`.
   Extract with `ditto -x -k`, verify with `codesign --verify --deep --strict`, and confirm
   Settings → General can check for updates. Keep the previous bundle available for rollback.

The public feed is https://github.com/ayala/LG-Mac-Display/releases/latest/download/appcast.xml.
The first fork release requires manual installation on machines running the upstream updater
or a build without Sparkle. Automatic updates may finish on quit or require user interaction.

## Stable local signing

The default DMG build and both fork packaging modes run `scripts/sign-local.sh`.
The signing Mac keeps the private key in Keychain. Store the 40-digit hexadecimal
certificate fingerprint from `security find-identity -p codesigning` in
`~/Library/Application Support/LG Mac Display/signing.sha1`. This file holds only
the public certificate selector. A missing pin or unavailable identity stops packaging.
Use the same certificate for every update. Compare `codesign -dr -` on both apps
before installing. An identity transition can require Keychain and Accessibility approval.

A self-signed local identity does not establish Gatekeeper trust on other Macs.
For Developer ID distribution, use the Developer ID signing and notarization path
in `scripts/build-dmg.sh --release` with the appropriate Apple credentials.
The GitHub workflow tests source only. Produce fork updates on the signing Mac and
keep using the existing Sparkle signing account for the archive and feed.

## Linked SDK

The release, DMG and UX scripts pass the SDK root through to Clang and check the final
Mach-O load command. With `otool -l`, verify `LC_BUILD_VERSION` shows `minos 15.0` and
`sdk 26.0` or newer. Swift Build can otherwise record SDK 15 and put all AppKit
windows into compatibility mode, even on a current Mac.

## Local build with updates

Build with the default SwiftPM traits (SSH and Updater) using the SDK flags in
`scripts/fork-release.sh`. From that build directory run
`./scripts/package-fork.sh "$PWD/release/local" --app-only` with a fresh output folder.
This embeds Sparkle and the fork’s pinned public key without generating a release or
accessing the private signing key. Install the app in Applications, then verify
Settings → General → Check for Updates and the automatic update preferences.
The `--disable-updater` DMG option is only for intentionally offline builds.

## Application icon

Run `./scripts/build-icon.sh` after changing `icons/LGMacDisplay.png`. Commit the source
and the generated `Sources/LGMacDisplay/Resources/AppIcon.icns` together. The menu bar
uses separate SF Symbols for connection states.

## UX validation app

`./script/build_and_run.sh` builds `dist/UXTesting/LGMacDisplayUXTesting.app` with
`UX_TESTING_APP` defined, a separate bundle id and no Sparkle metadata.

- `--snapshots` renders every view to `screenshots/snapshots/` with no extra permissions.
- `--chrome` briefly shows the actual panel and Settings window on test backdrops.
  It captures only the UX app’s own windows into `screenshots/chrome/` and checks that
  the panel shrinks in place. If Command Line Tools 27 lacks the SwiftUI State macro,
  set `SDKROOT` to an installed macOS 26 SDK for this preview.
- `--verify` and `--screenshot` drive the window through System Events and need Accessibility
  and Screen Recording permission for the calling terminal.
- If a run is interrupted, quit only `LGMacDisplayUXTesting`, never the production app.
