# Apogee Buddy

A beautifully designed, lightweight macOS menu-bar controller for Apogee audio
interfaces. Elegant gain knobs set the speaker and headphone volume
independently, and crisp live meters show every input and output. The interface
is inspired by Apogee Control 2 but uses public Core Audio APIs wherever
possible.

> **Tested with the Apogee Duet 3.** Other Apogee interfaces may work but have
> not been verified; device detection currently matches Duet models by name.

> 一款设计精美的 Apogee 音频接口 macOS 菜单栏轻量控制器：旋钮分别调节扬声器和耳机音量，
> 实时电平表显示每一路输入输出。目前仅在 Apogee Duet 3 上测试；其他型号不保证可用。

> **Independent project:** Apogee Buddy is not affiliated with or endorsed by
> Apogee. The private ApogeeGlue protocol was reverse-engineered for local
> interoperability and may change with an Apogee software or firmware update.

## Highlights

- **SP ("Main") output:** gain in whole dB, mute, and synchronization with
  Core Audio/system changes.
- **Independent HP output:** gain and mute through Apogee's local
  `ApogeeGlue` service.
- **Live meters:** SP and HP pre-fader stereo meters plus IN 1 / IN 2 peak
  meters, peak hold, and clip indicators.
- **Menu-bar meter:** the device icon shows SP L/R activity, falls back to HP
  while SP is muted, and clears when both outputs are muted.
- **Volume readout:** the icon's speaker ring briefly displays a changed
  SP/HP value in dB.
- **Hotkeys:** optional 1 dB F10/F11/F12 control for SP (the interface must be the
  default output), with Command + F10/F11/F12 controlling HP.
- **Hardware-knob indication:** inferred from gain changes reported by
  ApogeeGlue.
- **Autostart:** opt into launch at login through macOS `SMAppService`.
- **Native menu-bar UI:** one vertical IN 1, IN 2, SP, HP layout with light
  and dark appearance support.

The Glue connection and meters remain active while the interface is connected so
the menu-bar meter still works with the panel closed. Metering runs at 12 Hz
with the panel closed and 30 Hz while open (normally below 1% CPU).

## Requirements

- macOS 13 or later
- An Apogee audio interface (tested with the Duet 3)
- Apogee Control 2 installed if HP control and Glue meters are needed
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

The disk image is written to `build/Apogee-Buddy-1.0.0.dmg` and contains the app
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
ApogeeBuddy connects only to ApogeeGlue on `127.0.0.1` and exchanges the local
private protocol implemented in
[`GlueProtocol.swift`](Sources/ApogeeBuddy/GlueProtocol.swift).

If ApogeeGlue is unavailable, SP continues to work but HP controls and Glue
meters are disabled. A first panel connection after reboot may briefly register
as Apogee Control 2 to wake the meter stream without requiring Control 2 to be
opened.

Unsupported Apogee features include phantom power, input mode/gain control, DSP
mixer settings, and other Control 2 configuration.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for build, test, and manual verification
guidance. Security reports should follow [SECURITY.md](SECURITY.md).

## License and notices

Original project source is available under the [MIT License](LICENSE).
See [NOTICE.md](NOTICE.md) for third-party trademark and artwork notices.
