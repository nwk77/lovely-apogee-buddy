参考 Apogee Control 2 软件，做一 MacOS 上的轻量化的桌面工具，用于查看和控制 Duet 3 声卡的基本功能。
最好能在工具栏图标上点开就可以操作。
---

# Apogee Buddy

A lightweight macOS menu bar utility for the Apogee Duet 3. Click the menu bar icon to open a control panel.

## Features

- **Output volume + mute**: slider and mute button that stay in sync with hardware/system changes.
- **Input level meters**: In 1 / In 2 peak meters with peak hold and clip indicators (run only while the panel is open, so idle CPU stays at zero).
- **Menu bar status icon**: reflects volume level, mute, and a disconnected state.
- **Launch at Login** (via `SMAppService`).
- Shows device name, sample rate, and connection status; hot-plug aware.

It uses only public Core Audio APIs and does not depend on Apogee Control 2. Apogee-specific features (48V phantom power, Inst/Mic switching, input gain linking, DSP mixer, etc.) use a private protocol and are not supported.

## Build

Requires macOS 13+ and the Swift toolchain (Command Line Tools are enough).

```bash
scripts/build-app.sh            # outputs build/Apogee Buddy.app (universal arm64 + x86_64, ad-hoc signed)
scripts/build-app.sh --install  # also copies it to /Applications and launches it
```

The first time the panel opens, macOS asks for microphone permission. It is only used for the input meters; audio is never recorded.

For distribution to other Macs, set `SIGN_IDENTITY="Developer ID Application: …"` and notarize with `xcrun notarytool`.
