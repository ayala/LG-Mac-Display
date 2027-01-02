# Changelog

## 1.0.3 (build 46)

- In Automation, **Only turn on TV and lights with this display connected** now checks for the display again before automatic TV, screen and light commands, including retries. Connecting directly or through a dock works. Being on the same Wi-Fi alone is insufficient.
- Unplugging the display leaves the TV and lights as they are. Mac sleep still follows your sleep settings and respects other TV inputs and apps. Manual controls still work.

Requires Apple silicon and macOS 15 or later. This build is locally signed and is not Apple notarized.

## 1.0.2 (build 45)

- After the TV accepts your saved pairing, the app creates a new **LG Mac Display – TV pairing** item. It checks the saved copy before removing the matching old item. A conflicting item is left alone.
- Reconnecting with the same key skips unnecessary writes. If access to the saved pairing is denied, automatic attempts pause until you choose Connect.
- Hue and root access credentials are copied to clearly named items when used. Their originals are retained.

macOS may ask for access under the old name during migration. The app does not change your permission settings. Requires Apple silicon and macOS 15 or later. This build is locally signed and is not Apple notarized.

## 1.0.1 (build 44)

- General is now the first item in Settings, directly above TV.
- Opening or returning to TV leaves the name field unfocused. Click the name or press Tab to edit it.
- Shorter TV and Lighting notes fit on two lines at the compact Settings width.

Requires Apple silicon and macOS 15 or later. The app is locally signed and is not Apple notarized.

## 1.0 - LG Mac Display

- Control your LG display, audio output and lighting from the menu bar. Existing settings and TV pairing carry over.
- Settings puts all nine sections in a fixed sidebar. Click the green button to fit a longer pane vertically, then click again to restore the compact window. Extra content scrolls independently.
- This release starts a new version sequence at 1.0. Build 43 updates existing installations through the signed Sparkle feed.

Requires Apple silicon and macOS 15 or later. This locally signed build is not Apple notarized. When moving from an older signature, macOS may ask for Keychain access or Accessibility approval again.
