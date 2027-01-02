#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="${1:-release}"
APP_NAME="Kite"
APP_VERSION="${APP_VERSION:-0.8.0}"
APP_BUILD="${APP_BUILD:-1}"
APP_BUNDLE="${INSTALL_DIR:-$HOME/Applications}/${APP_NAME}.app"
ENTITLEMENTS_PATH="$ROOT_DIR/scripts/Kite.entitlements"

echo "Building ${APP_NAME} (${BUILD_CONFIG}, v${APP_VERSION})..."
cd "$ROOT_DIR"

SWIFT_BUILD_ARGS=(-c "$BUILD_CONFIG")
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  echo "Building Universal macOS binary (arm64 + x86_64)..."
  SWIFT_BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi
if [[ -n "${SWIFT_EXTRA_FLAGS:-}" ]]; then
  # shellcheck disable=SC2206
  SWIFT_BUILD_ARGS+=(${SWIFT_EXTRA_FLAGS})
fi

swift build "${SWIFT_BUILD_ARGS[@]}"

BIN_PATH="$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: executable not found at $BIN_PATH" >&2
  exit 1
fi

mkdir -p "$(dirname "$APP_BUNDLE")"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

# Generate native 4-color Kite Star AppIcon.icns
swift ${CLANG_MODULE_CACHE_PATH:+-module-cache-path "$CLANG_MODULE_CACHE_PATH"} \
  "$ROOT_DIR/scripts/generate-icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Kite</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.kiteapp.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Kite</string>
    <key>CFBundleDisplayName</key>
    <string>Kite</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Kite uses your microphone for voice dictation and real-time live voice sessions.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Kite uses macOS Speech Recognition to dictate your questions directly into the prompt bar.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Kite captures your screen so it can understand your active workspace, highlight elements, and automate tasks.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Kite interacts with macOS apps (Notes, Reminders, Calendar, Mail, Finder) when you ask it to perform actions.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>Kite shows your next upcoming meeting in the Notch Today strip when you enable Calendar access.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Kite shows your next upcoming meeting and meeting join link in the Notch Today strip when you enable Calendar access.</string>
</dict>
</plist>
PLIST

# Validate Info.plist and entitlements syntax so codesign binds metadata cleanly
plutil -lint "$APP_BUNDLE/Contents/Info.plist"
plutil -lint "$ENTITLEMENTS_PATH"

# Auto-detect a persistent Apple signing identity so macOS TCC permissions survive rebuilds.
# Priority: CODESIGN_IDENTITY env -> Developer ID Application -> Apple Development -> ad-hoc ('-')
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ {print $2; exit}' || true)"
fi
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}' || true)"
fi
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="-"
fi

echo "Signing ${APP_NAME}.app with identity: ${SIGN_IDENTITY}"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP_BUNDLE"
else
  # Use Hardened Runtime + entitlements for public distribution & notarization compatibility
  SIGN_ARGS=(--force --deep --options runtime --entitlements "$ENTITLEMENTS_PATH" --sign "$SIGN_IDENTITY")
  if [[ "${REQUIRE_TIMESTAMP:-0}" == "1" ]]; then
    codesign "${SIGN_ARGS[@]}" --timestamp "$APP_BUNDLE"
  else
    if ! codesign "${SIGN_ARGS[@]}" --timestamp "$APP_BUNDLE" 2>/dev/null; then
      echo "Notice: Timestamp server unreachable; signing without secure timestamp."
      codesign "${SIGN_ARGS[@]}" --timestamp=none "$APP_BUNDLE"
    fi
  fi
fi

codesign --verify --deep --strict "$APP_BUNDLE"

# Sanity-check that Info.plist is bound into the code signature
if codesign -dvv "$APP_BUNDLE" 2>&1 | grep -q "Info.plist=not bound"; then
  echo "Error: Info.plist was not bound into the code signature!" >&2
  exit 1
fi

echo "Built macOS app bundle at: $APP_BUNDLE"
file "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
echo "Launch with: open \"$APP_BUNDLE\""
