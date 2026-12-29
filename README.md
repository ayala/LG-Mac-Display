# LG Mac Display

An independent Apple silicon fork of [Samantha’s original app](https://github.com/thesammykins)
for using an LG webOS TV as a Mac display. It adds multi-brand light controls, wallpaper color
matching, display-aware wake and audio output selection. The original MIT license and
attribution are preserved. [Support the original developer](https://ko-fi.com/sammykins/tip).

## Screenshots

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/menu-dark.png">
    <img src="images/menu.png" width="300" alt="LG C2 on HDMI 1 with optical output and volume set to 24 on the Lounge Sonos">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/settings-picture-dark.png">
    <img src="images/settings-picture.png" width="485" alt="Picture settings on a rooted TV: pixel brightness, contrast, screen brightness, colour and sharpness for HDMI 1 in Game mode">
  </picture>
</p>

[Sound](images/settings-sound.png) · [Automation](images/settings-automation.png) · [Display Lock](images/settings-display.png) · [Panel Care](images/settings-panel-care.png)

## Features

- **Power with your Mac**: turns the TV on when the Mac wakes and off when it sleeps. A TV showing another input or a streaming app is left alone.
- **Display Lock**: holds the Mac's resolution, refresh rate and HDR, and optionally the TV's PC input label and picture mode, while the TV shows the Mac's input.
- **Menu bar controls**: power, screen off, input, sound output and a volume slider weighted towards the quiet end.
- **Volume keys**: choose the TV or a saved speaker independently of the TV's audio output.
- **Stays connected**: reconnects by itself after the TV or network drops, without waking the TV.
- **Cannot loop**: automation that repeats too often pauses itself and tells you.
- **Rooted TVs (optional)**: SSH or Telnet to a TV rooted with Homebrew Channel, with the key kept in the Keychain, for settings the normal connection cannot change.
- **Newer webOS**: secure `wss://<tv>:3001` first, falling back to `ws://<tv>:3000`.
- **Signed updates**: Sparkle 2 with signed GitHub release appcasts.
- **Network audio**: control an Arylic amplifier, one Sonos room or a Yamaha MusicCast main zone.

## Requirements

- macOS 15.0+
- LG webOS TV (2018 or newer recommended)
- TV and Mac on the same network
- Accessibility permission for keyboard media key capture

## Installation and updates

Download the arm64 ZIP from [GitHub Releases](https://github.com/ayala/LG-Mac-Display/releases/latest)
and extract **LG Mac Display.app** to Applications. Quit any previous copy first.
This fork shares its bundle ID, settings and Keychain service with the original app.
Use one copy at a time. Allow Accessibility for keyboard volume controls if desired.

Local fork builds use a persistent signing identity and are **not Apple notarized**. macOS may block first launch
or ask for renewed permissions. Sparkle checks only this fork’s feed. Both the feed and the
archive require EdDSA signatures. Settings → General provides automatic check and installation
options and a manual check. An older build without this fork’s key needs a one-time manual upgrade.

The popover shows **Update** when Sparkle has a signed update
available. Click once to install that version and restart. Sparkle shows progress
and any required prompts. A prepared update can resume without another download.
To check manually, choose **Settings → General → Check for Updates…**.

## Building

Use Swift 6.4 or later with the pinned packages. Run `swift build` and `swift test` in a
compatible Xcode toolchain. See [release instructions](docs/RELEASING.md) for local
packaging. The inherited DMG scripts are separate from the fork’s ZIP release process.

## Setup

On first launch the app asks for the TV's name, IP address and MAC address (both are under
Network in the TV's settings), then connects. The TV shows a prompt; accept it with the remote.
Give the TV a fixed IP address on your router so it does not change.

Everything else is in Settings, opened from the menu or with Command-comma:

- **TV**: addresses, which input the Mac is plugged into, connection status.
- **Sound**: choose **Add Speaker…**, enter the system, name and address, then **Check and Use**. Select the device for the slider and volume keys here or in the menu. Enable keyboard control in General. If the speaker stops answering, use **Retry** or explicitly choose LG TV.
- **Picture**: on a rooted TV, adjust the active preset. Release a slider to apply it. Use **Read Again** after switching inputs or changing settings with the remote.
- **Automation**: power and input behaviour, Wake-on-LAN options. Opening the menu checks status without waking the TV.
- **Display**: Display Lock.
- **Panel Care**: when the last pixel refresh ran, use since then, when the next is due, and making room for it while the Mac is locked or asleep, optionally only during set hours (rooted TVs).
- **General**: open at login, volume keys, updates. Under **Volume Keys**, choose **Follow Mac audio output**. Check **TV audio output** once. A single LG TV on HDMI is recognized automatically when possible. Switch outputs in Control Center or Sound to hand the keys between the Mac and the TV. **Volume keys now** shows the current route. **Always control TV** ignores the Mac output. **Off** leaves keys with macOS.
- **Advanced**: rooted TV access and the diagnostic log.

### Display-aware wake

In **Display**, select the external monitor or leave automatic LG detection enabled.
Display Lock need not be on. In **Automation**, enable **Only wake when connected to this display**
to require that monitor for automatic TV and light wakes. It starts off. macOS has up to
six seconds to report an online display. A sleeping panel can remain online. A powered-off
TV that disconnects its HDMI receiver may require manual wake. Being on AC power or the
same network does not qualify. Manual controls and sleep settings are independent.

### Lighting

Save more than one light in **Settings → Lighting**. An existing Yeelight keeps its name,
settings and automation. Choose **Add Light…** to add another without replacing it.
Select a saved light to rename it, adjust it or remove just that light. A name change is
local to this Mac. Each menu row shows that light’s power and brightness when supported.
Click its name to open its settings. Other lights continue working if one goes offline.

- **Yeelight** — Enable LAN Control, choose **Find Strips**, then **Add**. Discovery
  follows the strip’s device ID. **Use IP** is for a reserved IPv4 address only. A
  compatible strip later assigned that address could otherwise receive commands.
- **Govee** — Enable LAN Control in Govee Home for a compatible RGB light on the same
  network. Choose **Find Lights** and **Add**. The light must report power, brightness
  and RGB over LAN. Use a trusted LAN with multicast and UDP ports 4001–4003 available.
  The Mac needs exclusive use of UDP 4002. Govee controls the whole light without a
  configurable fade. Bluetooth-only, cloud-only and per-segment effects are unsupported.
- **Philips Hue** — Use a local Hue Bridge with current firmware and the v2 API.
  Choose **Find Bridges** or enter its reserved private IPv4 address. For a new bridge,
  press its physical link button and choose **Pair Bridge** within 30 seconds.
  Choose **List Lights** to add more lights on the paired bridge. The app verifies the
  Hue HTTPS certificate and bridge ID, and keeps one application key per bridge in
  Keychain. Removing a light leaves the bridge paired. If its IP changes, list the
  lights at the new address and add an existing light again to update the address.
  Color and brightness controls depend on each light’s capabilities.

Use a trusted local network. Yeelight and Govee local commands are unencrypted.
No cloud account is used by this app. Changes to manual color and brightness apply while
the light is on. Wake and sleep are independent per light and start off for new lights.
Choose **Turn on when this Mac or its display wakes** and, on color lights, choose
**Unchanged**, **Fixed** or **Match wallpaper**. Wake brightness is optional. The selected
transition applies where supported. Unattended wakes wait for user activity. A TV reconnect
alone does nothing. Sleep automation follows display sleep with Mac sleep as a fallback.

**Match wallpaper** samples the most common color from a thumbnail of the desktop image file
at wake. In **Lighting → Wallpaper display**, Automatic follows the TV choice in **Display**
or the only external LG. Select any primary or secondary display here to follow that screen
independently. Its saved identifier survives changes to display order. If it disconnects,
live updates pause and wake uses the fixed fallback color until it returns.

Enable **Follow wallpaper changes while awake** to check the desktop image after a Space
switch, display change or leaving System Settings. When macOS updates its wallpaper
store, the app also rechecks the selected display so Finder’s **Services → Set Desktop
Picture** can start the configured fade promptly. A check about every 30 seconds covers
missed changes and automatic rotations. The app reads only the wallpaper image. Live
updates change color only when the light is on and leave brightness alone. A Space
switch works when macOS reports a different image. Dynamic wallpapers may provide only a still frame or no readable file.
At wake, an unavailable or black sample uses your saved fallback. Choose a nonblack color.

### Rooted TVs

Root access is optional and off by default. With a TV rooted through Homebrew Channel and its SSH
server enabled, turn on **My TV is rooted** in Advanced, enter the TV's shell password once
(Homebrew Channel's default is `alpine`) and choose **Create Key and Install on TV**. The app
keeps its private key in the Keychain and remembers the TV's host key. Telnet is offered for TVs
that only expose that, but it is unencrypted and has no password.

## Development

See [AGENTS.md](AGENTS.md) for commands and rules, [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
for how the pieces fit, [docs/HARDWARE-VALIDATION.md](docs/HARDWARE-VALIDATION.md) for what still
needs checking on a real TV, and [docs/RELEASING.md](docs/RELEASING.md) for packaging.

## License

MIT License - see [LICENSE](LICENSE) for details.
