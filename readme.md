参考 Apogee Control 2 软件，做一 MacOS 上的轻量化的桌面工具，用于查看和控制 Duet 3 声卡的基本功能。
最好能在工具栏图标上点开就可以操作。
---

# Apogee Buddy

A lightweight macOS menu bar utility for the Apogee Duet 3. Click the menu bar icon to open a control panel.

## Features

- **SP output (speakers, "Main")**: gain knob (whole dB, shown on the knob) + mute, kept in sync with hardware/system changes via public Core Audio APIs.
- **Headphone (HP) output**: independent gain knob + mute, via Apogee's local `ApogeeGlue` service (see below).
- **Meters after a reboot**: a freshly started ApogeeGlue sends no meter data until Apogee Control 2 has registered with it. If none arrives shortly after the panel opens, Apogee Buddy registers briefly in the same way (as `Apogee Control 2`, then disconnects) so the meters work without opening Control 2 first. The stream then stays on until Glue restarts.
- **Output level meters**: SP and HP show a live pre-fader stereo level (left and right bars, independent of the volume setting) under the knob; the bars stay empty while that output is muted. Needs ApogeeGlue; hidden otherwise.
- **Input level meters**: IN 1 / IN 2 peak meters with peak hold and clip indicators. Levels come from ApogeeGlue, so macOS shows no microphone indicator. Without Glue they fall back to reading the input stream, which does show the indicator and asks for microphone permission.
- **Knob highlight**: the channel the hardware knob is adjusting (SP / HP / IN 1 / IN 2) is shown in the accent colour. The Duet 3 does not report the knob selection, so this is inferred from gain changes and appears once the knob is turned. Needs ApogeeGlue.
- **Volume keys**: with the optional **Hotkeys** switch in the panel footer, F10 / F11 / F12 (mute, down, up) change the SP volume in 1 dB steps instead of macOS's 4 dB steps (only while the Duet is the default output; otherwise they keep their system behaviour). Cmd + F10 / F11 / F12 do the same for the headphone level. Held keys repeat. This needs Accessibility access (System Settings → Privacy & Security → Accessibility), because the keys must be intercepted; the panel links to the setting. With it off, the system keys work as usual. Option and other modifiers keep their system meaning.
- **Level readout**: when the SP or HP level changes while the panel is closed (volume keys, hardware knob), the menu bar icon's circle briefly shows the new value in dB, then returns.
- **Layout**: four vertical columns, left to right: IN 1, IN 2, SP, HP. Each shows a knob (or clip light for inputs), a level meter, an icon and the name.
- **Menu bar status icon**: the Duet 3 mark with a live level meter above the speaker ring (SP; while SP is muted it shows HP instead, and it goes dark when both are muted): two columns (L/R) of two level LEDs plus a red Over LED (held for 1.5 s). The icon shows a mute slash only when both SP and HP are muted (or turned fully down), and is dimmed when disconnected. Level LEDs need ApogeeGlue.
- **Autostart** (launch at login) (via `SMAppService`).
- Shows device name, sample rate, and connection status; hot-plug aware.

The Glue connection and meters run whenever the Duet is connected, so the menu bar meter works with the panel closed: at 12 Hz while closed (under 1% CPU) and 30 Hz while the panel is open. The microphone fallback is only used while the panel is open.

### Headphone control and ApogeeGlue

Core Audio exposes only one output volume on the Duet 3 (the SP/speaker output, "Main" in Apogee's software). The headphone level lives in the
device's private control channel, which is owned by `ApogeeGlue`, a background service installed with Apogee Control 2.
Apogee Buddy speaks Glue's local protocol (reverse-engineered for interoperability; see
[GlueProtocol.swift](Sources/ApogeeBuddy/GlueProtocol.swift)) over `127.0.0.1` and only reads the device state and
writes the headphone `gain`/`mute` properties, with gain clamped to −64…0 dB.

- If Apogee's software isn't installed or Glue isn't running, the HP row is disabled; SP still works.
- A future Apogee software or firmware update could change this protocol.

Other Apogee-specific features (48V phantom power, Inst/Mic switching, input gain, DSP mixer, etc.) are not supported.

## Build

Requires macOS 13+ and the Swift toolchain (Command Line Tools are enough).

```bash
scripts/build-app.sh            # outputs build/Apogee Buddy.app (universal arm64 + x86_64, ad-hoc signed)
scripts/build-app.sh --install  # also copies it to /Applications and launches it
scripts/make-dmg.sh             # outputs build/Apogee-Buddy-<version>.dmg (drag-to-Applications installer)
swift test                      # protocol unit tests
```

Microphone permission is only requested if Apogee's background service is unavailable and the meters fall back to the input stream; audio is never recorded.

The ad-hoc signed dmg works on the build machine; on other Macs Gatekeeper will block it on first launch (right-click → Open, or `xattr -dr com.apple.quarantine`). For distribution to other Macs, set `SIGN_IDENTITY="Developer ID Application: …"` and notarize with `xcrun notarytool`.
