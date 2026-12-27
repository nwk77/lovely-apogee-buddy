# Lovely Apogee Buddy

A beautifully designed, lightweight macOS menu-bar controller for Apogee audio
interfaces. Translucent faders float over crisp live meters: they set the input
gain and the speaker and headphone volume independently, and every input and
output has its own meter. The interface is inspired by Apogee Control 2 but uses
public Core Audio APIs wherever possible.

> **Tested with the Apogee Duet 3 and JAM Plus.** Other Apogee interfaces may work
> but have not been verified; device detection matches Duet models by name and
> JAM Plus by name or USB product ID.

> 一款设计精美的 Apogee 音频接口 macOS 菜单栏轻量控制器：旋钮分别调节扬声器和耳机音量，
> 实时电平表显示每一路输入输出。支持 Duet 3 与 JAM Plus。目前在 Apogee Duet 3 和 JAM Plus 上测试；其他型号不保证可用。

> **Independent project:** Lovely Apogee Buddy is not affiliated with or endorsed by
> Apogee. The private ApogeeGlue protocol was reverse-engineered for local
> interoperability and may change with an Apogee software or firmware update.

<p align="center">
  <img src="docs/images/panel.png" alt="Lovely Apogee Buddy control panel in light and dark appearance" width="720">
</p>

## Highlights

- **SP ("Main") output:** gain in whole dB, mute, and synchronization with
  Core Audio/system changes.
- **Independent HP output:** gain and mute through Apogee's local
  `ApogeeGlue` service.
- **Input gain faders:** the Duet 3's IN 1 / IN 2 faders show and set the Mic or
  Instrument preamp gain (none on Line); the JAM Plus's IN fader sets its input gain.
- **Live meters:** SP and HP pre-fader stereo meters plus input peak meters
  with peak hold. Each channel is a groove-like track with its meter inside; the
  fader thumb is a translucent disc over the meter that shows the value in whole dB.
  It brightens on hover and presses in slightly while dragged. Drag it, click the
  track to jump, scroll, or hold Shift for fine steps. A channel's name above its
  track glows red while that input or output clips.
- **Volume limit:** a small triangle beside each output's track (SP/HP, or OUT on the
  JAM Plus) marks the highest level that output may reach. Drag it down to set the
  limit (an orange bubble shows the value while dragging; the part of the track above it
  is shaded); drag it back to the top or double-click it to remove the limit. The fader,
  the hotkeys, the hardware knob, other apps and the reset after wake-from-sleep are all
  held to it. Software can't stop the knob from turning, so a level above the limit is
  pulled back as soon as it is reported: it protects against slips, it is not a hardware
  guarantee. The limits are remembered per interface.
- **Menu-bar meter:** the device icon shows SP L/R activity (JAM Plus: the OUT
  level on its three LEDs), falls back to HP while SP is muted, and clears when
  both outputs are muted.
- **Two devices:** the panel and icons follow the connected Duet 3 or JAM Plus
  (see [Supported devices](#supported-devices)).
- **Volume dot:** a dot on the ring of the menu-bar icon's circle shows the volume on
  the same dB scale and 300° sweep as the faders: 7 o'clock is zero, 12 o'clock half,
  5 o'clock full. It shows SP by default (JAM Plus: OUT). After SP or HP is changed
  (volume keys, the hardware knob or another app) it shows the channel changed last,
  and stays on it until the other one changes. A muted channel's dot is drawn fainter.
- **Volume readout:** when SP or HP changes with the panel closed, the new value in dB
  briefly takes the place of the level LEDs, so the knob and its dot stay visible.
- **Hotkeys:** optional 1 dB F10/F11/F12 control for SP (the interface must be the
  default output), with Command + F10/F11/F12 controlling HP.
- **Hardware-knob indication:** inferred from gain changes reported by
  ApogeeGlue. The channel's icon sits on a disc in the system accent colour; the
  glyph is white or black, whichever is readable, so it stands out on any
  wallpaper behind the translucent panel and with any accent colour. A muted
  channel keeps its normal icon colour and gets a slash.
- **Autostart:** opt into launch at login through macOS `SMAppService`.
- **Native menu-bar UI:** one vertical layout (Duet 3: IN 1, IN 2, SP, HP;
  JAM Plus: IN, OUT) with a faint divider between the inputs and the outputs,
  muted colours that leave green to the meters, and light and dark appearance support.

The Glue connection and meters remain active while the interface is connected so
the menu-bar meter still works with the panel closed. Metering runs at 12 Hz
with the panel closed and 30 Hz while open (normally below 1% CPU).

## Screenshots

<p align="center">
  <img src="docs/images/states.png" alt="Muted SP, active HP and a clipping input" width="720">
</p>

The panel at a glance: a muted SP output (slashed icon, meters cleared), the HP icon
on an accent-coloured disc because the hardware knob is adjusting it, and IN 2's name
glowing red because that input is clipping. The thumbs of IN 1 / IN 2 show
the preamp gain, and a hairline separates the inputs from the outputs.
面板一览：SP 已静音（图标加斜线、电平表清空）、HP 图标放在强调色圆底上（硬件旋钮正在调节它）、IN 2 的通道名发出红色光晕
（该输入削波）。IN 1 / IN 2 的推子滑块显示当前前级增益，输入与输出之间有一条细分隔线。

<p align="center">
  <img src="docs/images/panel-jam-plus.png" alt="Lovely Apogee Buddy panel for the JAM Plus in light and dark appearance" width="720">
</p>

The JAM Plus panel has one input (IN, with its gain fader) and one output (OUT).
JAM Plus 面板只有一路输入（IN，带增益推子）和一路输出（OUT）。

<p align="center">
  <img src="docs/images/menu-bar.png" alt="Menu-bar icon states in light and dark menu bars" width="720">
</p>

The menu-bar icon is a tiny level meter, shown here for the Duet 3 (top two rows)
and the JAM Plus (bottom two rows) in light and dark menu bars. From left to right:
idle, rising level, loud signal, Over (red LED), a dB readout in place of the LEDs when the volume changes,
the dot showing the channel changed last (here 35%), muted, and disconnected. The dot
on the circle's ring normally shows the SP volume (here 70%). 菜单栏图标本身就是迷你电平表，
上面两行是 Duet 3，下面两行是 JAM Plus；从左到右依次为：无信号、电平上升、较大信号、
过载（红灯）、调音量时分贝数临时取代电平灯、圆点显示最后调节的通道的音量（此处 35%）、静音、未连接。
圆环上的圆点平时表示 SP 的音量（此处 70%），7 点钟为 0，12 点为一半，5 点钟为满。

*Screenshots are rendered from the app's real interface with sample levels.*

## Supported devices

| | Duet 3 | JAM Plus |
|---|---|---|
| Output volume and mute | Core Audio (SP) | Core Audio (OUT) |
| Independent headphone output (HP) | ApogeeGlue | – |
| Input gain fader | ApogeeGlue (Mic 0–65 dB, Instrument 0–45 dB; none on Line) | Core Audio (IN) |
| Input meters | ApogeeGlue, or the input stream as a fallback | Input stream (asks for Microphone permission) |
| Output meters | ApogeeGlue | Tap of the audio played to the device (macOS 14.2+) |
| Menu-bar meter | ApogeeGlue (SP L/R) | The three LEDs show the OUT level (2 level + red over) |
| Input type icons | ApogeeGlue | Fixed instrument icon |

The panel header and the menu-bar icon show the connected model (Duet 3 or JAM Plus);
while the interface is unplugged they keep showing the last one that was connected.

ApogeeGlue (installed with Apogee Control 2) doesn't know the JAM Plus, so it
is controlled through standard Core Audio only. Its OUT meter measures what apps
play to the interface with a Core Audio process tap, before the interface's volume;
macOS asks once for System Audio Recording access, nothing is recorded, and the
tapped audio still plays normally. Without that access, or on macOS 13 and 14.0–14.1,
the OUT meter and the menu-bar LEDs stay dark. The tap runs while the interface is
connected, so macOS shows its audio-recording indicator.

## Requirements

- macOS 13 or later
- An Apogee Duet 3 or JAM Plus (other Apogee interfaces are unverified)
- Apogee Control 2 installed if Duet HP control and Glue meters are needed
- Accessibility permission only when the optional Hotkeys feature is enabled

SP control uses Core Audio and still works without Apogee's background service.
If ApogeeGlue is unavailable, input meters fall back to the input stream. That
fallback requests Microphone permission; audio is never recorded or uploaded.

## Build

The project uses Swift Package Manager and requires no third-party Swift
packages. Apple's Command Line Tools are sufficient.

```bash
swift test
scripts/build-app.sh
```

The app is written to:

```text
build/Apogee Buddy.app
```

The build script creates a universal arm64/x86_64 binary and signs it ad-hoc.
To copy it to `/Applications` and launch it:

```bash
scripts/build-app.sh --install
```

## Create a dmg

```bash
scripts/make-dmg.sh
```

The disk image is written to `build/Apogee-Buddy-1.2.7.dmg` and contains the app
plus an `Applications` alias for drag-and-drop installation.

Ad-hoc signing is intended for local use. Gatekeeper can block it on another
Mac. For public distribution:

1. Set `SIGN_IDENTITY="Developer ID Application: …"` while building.
2. Notarize the dmg with `xcrun notarytool`.
3. Staple the notarization ticket and test a clean first launch.

`assets/AppIcon.icns` can be regenerated with:

```bash
python3 scripts/make-icon.py
```

That script uses Pillow and `iconutil`.

## Permissions

- **Microphone:** requested only for the fallback input meter path when
  ApogeeGlue is unavailable. The app reads peak data and never stores audio.
- **Accessibility:** required only for Hotkeys because Cmd/F10-F12 must be
  intercepted before macOS handles the normal system volume command.
- **Login item:** approval may be required in System Settings when Autostart is
  first enabled.

## How HP control works

Core Audio exposes SP volume and mute, but not the independent HP level.
Lovely Apogee Buddy connects only to ApogeeGlue on `127.0.0.1` and exchanges the local
private protocol implemented in
[`GlueProtocol.swift`](Sources/ApogeeBuddy/GlueProtocol.swift).

If ApogeeGlue is unavailable, SP continues to work but HP controls and Glue
meters are disabled. A freshly started ApogeeGlue (after a reboot, or after the
restart described below) streams no meters until Apogee Control 2 has registered,
so when no meter data arrives on a new connection, Apogee Buddy briefly registers
as Apogee Control 2 to wake the stream, without requiring Control 2 to be opened.
This is done once per connection and again whenever Glue drops it.

Unsupported Apogee features include phantom power, switching an input between
Mic / Instrument / Line, DSP mixer settings, and other Control 2 configuration.

### Wrong level or mute state after sleep (Duet 3)

After the Mac sleeps and wakes, ApogeeGlue can lose the Duet 3's output state.
A muted output (SP or HP) is then shown as unmuted, for example HP at 0 dB
instead of -64 dB muted, while the Duet 3 itself is unchanged. Apogee Control 2
shows the same wrong values, and only restarting ApogeeGlue (or rebooting)
makes it read the hardware again. The HP case was reproduced without Apogee
Buddy or Control 2 running, so it is a bug in Apogee's software.

Apogee Buddy fixes this by restarting ApogeeGlue after every wake, so the panel
shows the correct state again, and then wakes the meter stream of the new
ApogeeGlue as above. ApogeeGlue runs as root, so this needs a one-time,
optional setup that lets your account run exactly one command without a password:

```bash
sudo bash "/Applications/Apogee Buddy.app/Contents/Resources/install-glue-reset.sh"
```

The panel shows a "Fix wrong level after sleep…" link (Duet 3 only) that
copies this command until the rule is installed. The rule is written to
`/etc/sudoers.d/apogee-buddy-glue-reset` and allows only
`/bin/launchctl kickstart -k system/com.apogeedigital.apogeeglue`. Remove it with
the same command plus `--uninstall`. Without the rule Apogee Buddy changes nothing
on your system. Restarting ApogeeGlue takes a few seconds and does not re-enumerate
the Duet (checked in the system log); an open Apogee Control 2 loses its connection
meanwhile and may need to be reopened. To restart it by hand:
`sudo launchctl kickstart -k system/com.apogeedigital.apogeeglue`.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for build, test, and manual verification
guidance. Security reports should follow [SECURITY.md](SECURITY.md).

## License and notices

Original project source is available under the [MIT License](LICENSE).
See [NOTICE.md](NOTICE.md) for third-party trademark and artwork notices.
