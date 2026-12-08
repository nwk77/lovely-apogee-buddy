# Contributing

Bug reports and pull requests are welcome. Please keep changes focused and do
not commit generated `.build/` or `build/` artifacts.

## Development

Requirements:

- macOS 13 or later
- Swift 5.9 or later (the Xcode Command Line Tools are sufficient)

Run the unit tests and build the app:

```bash
swift test
scripts/build-app.sh
```

The first `swift test` run may download SwiftPM metadata, but this project
currently has no third-party package dependencies.

## Manual checks

This app depends on Apogee Control 2's local `ApogeeGlue` service and a
connected Apogee interface (so far only the Duet 3 has been tested) for complete
manual testing. When changing device control or
the menu-bar UI, please verify:

- SP and HP gain/mute independently
- meters update while the panel is open and closed
- mute and disconnected states in the menu-bar icon
- light and dark menu-bar appearances
- Autostart state
- hotkey behaviour, including Accessibility permission

Do not include recordings, device identifiers, logs with user data, or a
signed/notarized release artifact in a pull request.

## Release signing

Local builds are ad-hoc signed. For public distribution, use a Developer ID
Application identity and notarize the dmg with Apple's tools. Signing
credentials and notarization secrets must never be committed.
