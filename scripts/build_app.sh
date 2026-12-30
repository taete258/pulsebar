#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
APP_NAME="PulseBar"
BUNDLE_DIR="${PROJECT_ROOT}/dist/${APP_NAME}.app"
CONTENTS_DIR="${BUNDLE_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

echo "==> Building ${APP_NAME} (Release, -Osize, Dead-Code Stripping)..."
cd "${PROJECT_ROOT}"
swift build -c release \
  -Xswiftc -Osize \
  -Xlinker -dead_strip

BIN_PATH="${PROJECT_ROOT}/.build/release/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Error: Built binary not found at ${BIN_PATH}" >&2
  exit 1
fi

rm -rf "${BUNDLE_DIR}"
mkdir -p "${MACOS_DIR}" "${CONTENTS_DIR}/Resources"
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"

# Embed macOS AppIcon.icns if present
if [[ -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]]; then
  cp "${PROJECT_ROOT}/Resources/AppIcon.icns" "${CONTENTS_DIR}/Resources/AppIcon.icns"
fi

# Strip local debug symbols for minimal disk size
strip -r -u "${MACOS_DIR}/${APP_NAME}" || true
chmod 755 "${MACOS_DIR}/${APP_NAME}"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>PulseBar</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.personal.pulsebar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>PulseBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>PulseBar reads today's calendar events locally to display them inside the Date &amp; Time popover. No data leaves your Mac.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>PulseBar reads today's calendar events locally to display them inside the Date &amp; Time popover. No data leaves your Mac.</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>macOS requires Location access so PulseBar can display the current Wi-Fi network name (SSID) in the Wi-Fi popover. Your location is never tracked or transmitted.</string>
    <key>NSLocationUsageDescription</key>
    <string>macOS requires Location access so PulseBar can display the current Wi-Fi network name (SSID) in the Wi-Fi popover. Your location is never tracked or transmitted.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>PulseBar uses Automation to open macOS Notification Center when you click the Date &amp; Time menu bar item.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <false/>
    </dict>
</dict>
</plist>
PLIST

echo "==> Signing ${APP_NAME}.app with Hardened Runtime (--options runtime)..."
codesign --force --sign - --options runtime "${BUNDLE_DIR}"
codesign --verify --deep --strict --verbose=2 "${BUNDLE_DIR}"

echo "==> Bundle ready: ${BUNDLE_DIR}"
du -sh "${BUNDLE_DIR}" "${MACOS_DIR}/${APP_NAME}"
