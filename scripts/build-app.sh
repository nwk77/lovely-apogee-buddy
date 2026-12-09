#!/usr/bin/env bash
# Builds "Apogee Buddy.app" into ./build. Usage: scripts/build-app.sh [--install]
#   --install  copy the app to /Applications and launch it
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="Apogee Buddy"
BUNDLE_ID="${BUNDLE_ID:-local.apogee-buddy}"
VERSION="${VERSION:-1.2.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"   # "-" = ad-hoc; set to a "Developer ID Application: …" identity to distribute
APP="build/${APP_NAME}.app"

# Build each arch separately (multi-arch `swift build` requires full Xcode), then merge.
BINS=()
for ARCH in arm64 x86_64; do
    swift build -c release --triple "${ARCH}-apple-macosx13.0"
    BINS+=("$(swift build -c release --triple "${ARCH}-apple-macosx13.0" --show-bin-path)/ApogeeBuddy")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/ApogeeBuddy"
cp assets/InputIcon*.png assets/Duet3Icon*.png assets/JamPlusIcon*.png assets/AppIcon.icns scripts/install-glue-reset.sh "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>ApogeeBuddy</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSMicrophoneUsageDescription</key><string>Apogee Buddy reads the interface's inputs to display level meters. Audio is never recorded or stored.</string>
    <key>NSAudioCaptureUsageDescription</key><string>Apogee Buddy measures the level of the audio played to your interface to display its output meter. Audio is never recorded or stored.</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --options runtime --timestamp=none \
    --entitlements scripts/ApogeeBuddy.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    osascript -e 'quit app "Apogee Buddy"' 2>/dev/null || true
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP" /Applications/
    open "/Applications/${APP_NAME}.app"
    echo "Installed to /Applications"
fi
