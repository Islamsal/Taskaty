#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DIST_DIR="${PROJECT_ROOT}/dist"
APP_BUNDLE="${DIST_DIR}/Taskaty.app"
DMG_PATH="${DIST_DIR}/Taskaty.dmg"
VOL_NAME="Taskaty"

if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "==> dist/Taskaty.app not found; building release bundle first..."
  "${SCRIPT_DIR}/build_app.sh" --release
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/taskaty-dmg.XXXXXX")"
trap 'rm -rf "${STAGING_DIR}"' EXIT

echo "==> Preparing DMG staging directory..."
cp -R "${APP_BUNDLE}" "${STAGING_DIR}/Taskaty.app"
ln -s /Applications "${STAGING_DIR}/Applications"

rm -f "${DMG_PATH}"
echo "==> Creating ${DMG_PATH}..."
hdiutil create \
  -volname "${VOL_NAME}" \
  -srcfolder "${STAGING_DIR}" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "${DMG_PATH}"

echo ""
echo "==> DMG ready:"
ls -lh "${DMG_PATH}"
hdiutil verify "${DMG_PATH}"
