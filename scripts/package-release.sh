#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Kite"
APP_VERSION="${APP_VERSION:-0.4.0}"
RELEASE_TAG="${RELEASE_TAG:-v${APP_VERSION}-alpha}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
STAGE_DIR="$DIST_DIR/stage"
DMG_STAGING="$DIST_DIR/dmg-root"
DMG_PATH="$DIST_DIR/${APP_NAME}-${RELEASE_TAG}-macos.dmg"
ZIP_PATH="$DIST_DIR/${APP_NAME}-${RELEASE_TAG}-macos.zip"
CHECKSUM_PATH="$DIST_DIR/SHA256SUMS.txt"

rm -rf "$STAGE_DIR" "$DMG_STAGING" "$DMG_PATH" "$ZIP_PATH" "$CHECKSUM_PATH"
mkdir -p "$STAGE_DIR" "$DMG_STAGING"

echo "==> Packaging ${APP_NAME} ${RELEASE_TAG} for public macOS distribution..."

# Default to Universal (Apple Silicon + Intel) unless explicitly overridden
UNIVERSAL_FLAG="${UNIVERSAL:-1}"
INSTALL_DIR="$STAGE_DIR" \
APP_VERSION="$APP_VERSION" \
UNIVERSAL="$UNIVERSAL_FLAG" \
  "$ROOT_DIR/scripts/build-app.sh" release

APP_BUNDLE="$STAGE_DIR/${APP_NAME}.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: staged app bundle missing at $APP_BUNDLE" >&2
  exit 1
fi

# Create clean .zip preserving macOS metadata and code signatures
echo "==> Creating ZIP archive: $ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

# Create drag-to-Applications .dmg disk image
echo "==> Creating DMG installer: $DMG_PATH"
cp -R "$APP_BUNDLE" "$DMG_STAGING/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGING/Applications"

hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

# Optional Apple Notarization (set NOTARY_PROFILE to a keychain profile created via `xcrun notarytool store-credentials`)
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Submitting DMG for Apple notarization (profile: ${NOTARY_PROFILE})..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"

  echo "==> Submitting ZIP for Apple notarization..."
  xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP_BUNDLE"
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
  echo "==> Notarization & stapling complete!"
else
  echo "Note: NOTARY_PROFILE not set — skipping Apple notarization."
  echo "      Users downloading from the internet may need Right-Click -> Open or:"
  echo "      xattr -dr com.apple.quarantine /Applications/${APP_NAME}.app"
fi

# Generate SHA-256 checksums
(
  cd "$DIST_DIR"
  shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$ZIP_PATH")" > "$CHECKSUM_PATH"
)

# Clean up intermediate staging directories
rm -rf "$STAGE_DIR" "$DMG_STAGING"

echo ""
echo "==> Public release artifacts ready in: $DIST_DIR"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$CHECKSUM_PATH"
cat "$CHECKSUM_PATH"
