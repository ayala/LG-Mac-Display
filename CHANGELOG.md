# Changelog

## 1.0.2 (build 45)

- LG Mac Display now renames existing TV pairing, Hue bridge and root access credentials in place as each is used. An existing destination item takes priority.
- Reconnecting skips unchanged pairing keys. Changed credentials update the same Keychain item so its access list can stay in place.
- If Keychain access is denied, automatic TV connections pause. Choose Connect to try again.

macOS may still ask for approval during the move, possibly under the previous item name. This update does not grant permissions or reset Keychain. Requires Apple silicon and macOS 15 or later. The app is locally signed and is not Apple notarized.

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
