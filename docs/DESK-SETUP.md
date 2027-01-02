# Set up your desk

[LG Mac Display](../README.md) · [Download](https://github.com/ayala/LGMacDisplay/releases/latest) · [Hardware notes](HARDWARE-VALIDATION.md)

Start with the TV paired and the Mac’s HDMI input selected in **Settings → TV**. The network connection carries commands, while the video cable carries the picture. A DHCP reservation for the TV helps keep its saved IP address valid.

## Switch between headphones and the TV

1. Select **LG TV** under **Sound → Slider and keys**. To use an external speaker, choose **Add Speaker…**, enter its system, name and address, then **Check and Use**.
2. In **General**, choose **Follow Mac audio output**. Select **TV audio output** or **Mac output for speaker**. When the Mac exposes one recognizable LG TV on HDMI, the app can match it automatically.
3. Choose that output in Control Center. Check **Volume keys now**, then switch to headphones and check it again. The selected output determines which device receives a key press. The active window and pointer position don’t enter the decision.
4. If the keys stay with macOS, check the device connection and the app’s Accessibility permission. A saved network speaker that stops responding can be retried or switched back to **LG TV**.

Choosing the target for the slider and keys doesn’t change where the TV sends sound. Use **TV audio** to switch the TV’s output.

## Pair a light

Open **Lighting → Add Light…** for each device. Give each one a local name, such as *Desk* or *Shelf*. Use a trusted network. The app sends Yeelight and Govee commands over unencrypted LAN connections.

| Device | How to connect | What to check |
| --- | --- | --- |
| Yeelight strip | Enable LAN Control, then **Find Strips → Add**. | Discovery identifies the strip by device ID. Use **Use IP** only for a reserved IPv4 address. |
| Govee RGB light | Enable LAN Control in Govee Home, then **Find Lights → Add**. | The light must report power, brightness and RGB locally. Allow multicast and UDP 4001–4003 on the LAN. The app needs UDP 4002 free. Control applies to the whole light. |
| Philips Hue | Choose **Find Bridges** or enter a reserved private IPv4 address. Press the bridge link button, then **Pair Bridge** within 30 seconds. | Use a bridge with the v2 API. **List Lights** lets you add more lamps. Capabilities vary by lamp. Removing a lamp keeps its bridge paired. |

A Hue Bridge key is stored in Keychain. If the bridge changes address, list its lights at the new address and add an existing lamp again to refresh the saved address. Bluetooth-only and cloud-only lights aren’t supported.

## Match the wallpaper on one screen

Select a color light and enable wake control. Choose **Match wallpaper** and pick the display. **Automatic** uses the screen selected in **Display** or the only external LG. A manual selection lets a second display supply the color.

At wake, the app samples a thumbnail of the desktop image and chooses a dominant color. Choose a nonblack fallback for a missing display, a black sample or an unreadable file. A dynamic wallpaper can expose only a still image.

**Follow wallpaper changes while awake** updates color when the selected wallpaper changes. It preserves brightness and leaves an off light off. If the screen disconnects, live updates pause until it returns. A change of Space is detectable when macOS reports a different desktop image. Transitions depend on the light. Govee LAN has no adjustable fade here.

## Wake only at this desk

Select the external LG in **Display** and enable **Automation → Only turn on TV and lights with this display connected**. A direct connection or a dock works. Wi-Fi alone doesn’t count. Unplugging leaves the TV and lights as they are. Mac sleep still follows your sleep settings. This works independently of Display Lock. The app waits up to six seconds for macOS to report the monitor. The TV and lights can each have their own wake and sleep settings.

If the TV drops its HDMI connection completely while off, macOS may have no monitor to report. Wake it manually or disable that condition. For network wake, check the TV’s standby network settings and the saved MAC address. Opening the menu alone won’t send a wake command.

## Optional TV controls

Standard pairing works without root. **Advanced** can connect to an already rooted TV using Homebrew Channel. Prefer SSH, verify the TV identity and use **Create Key and Install on TV** to configure key access. The private key stays in Keychain. Legacy Telnet is unencrypted.

On supported rooted TVs, **Picture** adjusts the active preset. After switching inputs, use **Read Again**. **Panel Care** can reserve time for a refresh while the Mac is locked or asleep. Its hours limit when this can happen. They don’t force a refresh. Check [the hardware notes](HARDWARE-VALIDATION.md) for model-specific limitations.

## Build from source

Use an Xcode toolchain that supports the Swift 6.1 package manifest and the pinned dependencies. Run these commands from the project directory.

```sh
swift build --force-resolved-versions
swift test --force-resolved-versions
```

The package enables the local audio integrations, Sparkle and SSH by default. Use [the project guide](../AGENTS.md) for offline UI renders and [the signing guide](RELEASING.md) for packaging. Compiling the app doesn’t require access to this fork’s release signing keys.
