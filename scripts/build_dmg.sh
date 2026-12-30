#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_ROOT="${SCRIPT_DIR:h}"
APP_NAME="PulseBar"
VERSION="1.1.1"
APP_BUNDLE="${PROJECT_ROOT}/dist/${APP_NAME}.app"
DMG_PATH="${PROJECT_ROOT}/dist/${APP_NAME}-${VERSION}-arm64.dmg"

if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "==> ${APP_BUNDLE} not found; building first..."
  zsh "${SCRIPT_DIR}/build_app.sh"
fi

STAGING_DIR="$(mktemp -d -t pulsebar-dmg)"
trap 'rm -rf "${STAGING_DIR}"' EXIT

echo "==> Staging ${APP_NAME}.app and /Applications symlink..."
ditto "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> Creating compressed DMG (${DMG_PATH})..."
rm -f "${DMG_PATH}"
hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${STAGING_DIR}" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "${DMG_PATH}"

echo "==> Verifying DMG integrity..."
hdiutil verify "${DMG_PATH}"

echo "==> Ready: ${DMG_PATH}"
ls -lh "${DMG_PATH}"
