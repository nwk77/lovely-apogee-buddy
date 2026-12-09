#!/usr/bin/env bash
# Packages build/Apogee Buddy.app into a drag-to-Applications disk image.
# Usage: scripts/make-dmg.sh [--no-build]   (output: build/Apogee-Buddy-<version>.dmg)
#   Set SIGN_IDENTITY="Developer ID Application: …" to sign the app and the dmg.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="Apogee Buddy"
VERSION="${VERSION:-1.2.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/${APP_NAME}.app"
DMG="build/Apogee-Buddy-${VERSION}.dmg"

if [[ "${1:-}" != "--no-build" ]]; then
    VERSION="$VERSION" SIGN_IDENTITY="$SIGN_IDENTITY" scripts/build-app.sh
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG" >/dev/null

if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" "$DMG"
fi
hdiutil verify "$DMG" >/dev/null
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
