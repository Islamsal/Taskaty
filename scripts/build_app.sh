#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_ROOT}"

CONFIG="release"
REGEN_ICON=0

for arg in "$@"; do
  case "${arg}" in
    --debug)
      CONFIG="debug"
      ;;
    --release)
      CONFIG="release"
      ;;
    --regen-icon)
      REGEN_ICON=1
      ;;
    -h|--help)
      echo "Usage: $0 [--release|--debug] [--regen-icon]"
      exit 0
      ;;
    *)
      echo "Unknown option: ${arg}" >&2
      exit 1
      ;;
  esac
done

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-modcache}"
export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-/tmp/swift-modcache}"
SWIFTPM_CACHE_PATH="${SWIFTPM_CACHE_PATH:-/tmp/swiftpm-cache}"
mkdir -p "${CLANG_MODULE_CACHE_PATH}" "${SWIFT_MODULECACHE_PATH}" "${SWIFTPM_CACHE_PATH}"

# MacOSX27.3.sdk turns @State into SwiftUIMacros.StateMacro, which fails under
# Command Line Tools (no libSwiftUIMacros.dylib). Prefer MacOSX26.5.sdk when installed
# unless the caller explicitly overrode SDKROOT.
if [[ -z "${SDKROOT:-}" && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  echo "==> Using SDKROOT=${SDKROOT}"
fi

ICON_PATH="${PROJECT_ROOT}/Resources/AppIcon.icns"
INFO_PLIST_SRC="${PROJECT_ROOT}/Resources/Info.plist"

if [[ "${REGEN_ICON}" -eq 1 || ! -f "${ICON_PATH}" ]]; then
  echo "==> Generating Resources/AppIcon.icns..."
  swift -module-cache-path "${SWIFT_MODULECACHE_PATH}" "${SCRIPT_DIR}/generate_icon.swift"
fi

echo "==> Building Taskaty (${CONFIG})..."
swift build -c "${CONFIG}" \
  --product Taskaty \
  --cache-path "${SWIFTPM_CACHE_PATH}" \
  -Xswiftc -module-cache-path -Xswiftc "${SWIFT_MODULECACHE_PATH}" \
  -Xcc -fmodules-cache-path="${CLANG_MODULE_CACHE_PATH}"

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path \
  --cache-path "${SWIFTPM_CACHE_PATH}" \
  -Xswiftc -module-cache-path -Xswiftc "${SWIFT_MODULECACHE_PATH}" \
  -Xcc -fmodules-cache-path="${CLANG_MODULE_CACHE_PATH}")"
BIN_PATH="${BIN_DIR}/Taskaty"

if [[ ! -f "${BIN_PATH}" ]]; then
  echo "ERROR: Built executable not found at ${BIN_PATH}" >&2
  exit 1
fi

DIST_DIR="${PROJECT_ROOT}/dist"
APP_BUNDLE="${DIST_DIR}/Taskaty.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/Taskaty"
chmod +x "${MACOS_DIR}/Taskaty"
cp "${ICON_PATH}" "${RESOURCES_DIR}/AppIcon.icns"
cp "${INFO_PLIST_SRC}" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

echo "==> Ad-hoc code signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

echo ""
echo "==> Verification:"
file "${MACOS_DIR}/Taskaty"
echo "--- Architectures ---"
lipo -info "${MACOS_DIR}/Taskaty" || true
echo "--- Minimum macOS Version (minos) ---"
otool -l "${MACOS_DIR}/Taskaty" | grep -A 5 -E "LC_BUILD_VERSION|LC_VERSION_MIN_MACOSX" || true
echo "--- Signature ---"
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"
echo ""
echo "Successfully built: ${APP_BUNDLE}"
