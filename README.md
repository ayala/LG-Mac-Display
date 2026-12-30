<p align="center">
  <img src="images/app-icon.png" width="192" height="192" alt="LG Mac Display app icon">
</p>
<h1 align="center">LG Mac Display</h1>
<p align="center">
  Control an LG webOS TV, the speakers you use with it and the lights around your desk from the Mac menu bar.
</p>
<p align="center">
  <a href="https://github.com/ayala/LGMacDisplay/releases/latest"><strong>Download for Apple silicon</strong></a> ·
  <a href="#connect-your-tv">Connect your TV</a> ·
  <a href="docs/DESK-SETUP.md">Desk setup guide</a> ·
  <a href="CHANGELOG.md">What's new</a>
</p>

I use a 42-inch LG C3 as my Mac monitor. When I sat down at my desk and woke my Mac, the screen would often stay dark. I couldn’t get the TV to turn on reliably with my Mac until I came across [LG TV Menu Bar](https://github.com/thesammykins/LGTVMenuBar). That solved the problem that brought me to the project and gave me a starting point for everything I’ve added since.

I wanted my volume keys to follow the audio output I picked on my Mac. Then I added controls for my desk lights, wallpaper color sync and automations that bring the TV and lights on when I sit down to work.

<p align="center">
  <a href="https://ko-fi.com/eayala/tip"><img src="https://cdn.prod.website-files.com/5c14e387dab576fe667689cf/670f5a01c01ea9191809398c_support_me_on_kofi_blue.avif" alt="Support my work on LG Mac Display on Ko-fi" height="36"></a>
</p>

## One menu for the desk

<table>
<tr>
<td width="46%" align="center">
<img src="images/desk-menu.png" width="360" alt="Connected LG OLED on HDMI 2 with volume, input, TV audio, Screen Off and Desk Light controls">
</td>
<td valign="middle">

**Check the input.** See what the TV is showing before switching to the Mac. Opening the menu checks the connection without waking a sleeping TV.

**Adjust the room.** Drag the volume slider or toggle a desk light. Click a light’s name to open its own controls.

**Take a break.** Choose **Screen Off** to blank the panel while the TV stays on, or **Turn TV Off** when you’re finished.

</td>
</tr>
</table>

## Where do the volume keys go?

Choose the device in **Sound → Slider and keys**, then set **General → Volume key behavior**. The TV’s own audio output is a separate choice.

| If you want to… | Choose |
| --- | --- |
| Use the TV on HDMI and switch back to headphones | **Follow Mac audio output**. Map the TV or speaker to its Mac audio output. The app handles the keys when that output is active and the target is available. macOS handles other outputs. |
| Keep adjusting the same device while switching Mac outputs | **Always control TV** or **Always control speaker**, depending on your target. |
| Let macOS handle every press | **Off**. The menu slider remains available. |

Switch outputs in Control Center and watch **Volume keys now**. Moving a window between displays leaves the audio route unchanged. The app can also control a compatible Arylic amplifier, a Sonos room or the main zone of a Yamaha MusicCast receiver.

<p align="center">
  <img src="images/general-1.0.png" width="536" alt="General at the top of the nine-section sidebar, with Follow Mac audio output enabled and volume keys currently handled by MacBook Pro Speakers">
  <br><sub>General in the original 1.0 build. The Mac speakers are active, so macOS handles the keys.</sub>
</p>

## Let the lights follow a display

Pick a light in **Lighting** and choose **Match wallpaper**. On a two-display desk, you can follow the wallpaper on the LG even while working on the laptop. The app reads the wallpaper image file. It doesn’t sample live video or record your screen.

Each light has its own wake color, brightness and sleep behavior. Live wallpaper changes leave brightness alone and only affect lights that are already on. [Set up Yeelight, Govee LAN or a Hue Bridge](docs/DESK-SETUP.md#pair-a-light).

<details>
<summary>See the full Lighting pane, including the fallback color and wake controls</summary>
<p align="center">
  <img src="images/wallpaper.png" width="560" alt="Lighting pane expanded vertically with a saved Yeelight, wallpaper display, fallback color and wake brightness">
</p>
</details>

## When the Mac wakes up

- **At the desk** — Select the LG in **Display**. In **Automation**, enable **Only wake when connected to this display** so the TV and lights wake only when the Mac detects that screen.
- **During a movie** — Power and input automation check what the TV is showing and whether the app woke it. A streaming app or another input can prevent an automatic switch or shutdown.
- **After reconnecting** — Display Lock can restore a chosen resolution, refresh rate and HDR setting on the Mac while the TV is on the Mac’s input.

Some picture controls, TV-side display settings and panel care features require a rooted TV. [What works on your hardware](docs/HARDWARE-VALIDATION.md) lists confirmed behavior and open checks.

## Connect your TV

1. Use an **Apple silicon Mac running macOS 15 or later** and an LG webOS TV on the same local network. Connect the Mac’s video output to the TV. The app controls the TV over the network.
2. [Download the latest arm64 ZIP](https://github.com/ayala/LGMacDisplay/releases/latest), extract **LG Mac Display.app** and move it to Applications. Quit older copies first. The fork shares the original app’s settings and Keychain identity.
3. Give the TV a name and enter its IP and MAC addresses from the TV’s network settings. Accept the pairing request on the TV with its remote. In **TV**, select the HDMI input used by the Mac.
4. Open Settings with the gear or **⌘,**. Grant Local Network access if macOS asks. Accessibility is needed for volume key capture. You can leave it off and use the slider.

**Updates and trust.** The downloadable build is locally signed and isn’t Apple notarized. macOS may block first launch or ask for Keychain or Accessibility approval after a signing change. **General → Check for Updates** checks this fork’s signed Sparkle feed. Automatic checks and installation have separate switches. [How signing works](docs/RELEASING.md)

---

**For contributors** · [Build and test](docs/DESK-SETUP.md#build-from-source) · [Architecture](docs/ARCHITECTURE.md) · [Release process](docs/RELEASING.md)

LG Mac Display is an independent fork of [LG TV Menu Bar](https://github.com/thesammykins/LGTVMenuBar). [Support the original developer](https://ko-fi.com/sammykins/tip) · [MIT license](LICENSE)
