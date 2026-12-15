#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_OUT="${APP_DIR}/build"
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
DMG_NAME="DroidBridge-${APP_VERSION}-arm64-USB.dmg"
DMG_PATH="${BUILD_OUT}/${DMG_NAME}"
STAGE_DIR="${BUILD_OUT}/dmg_staging"
APP_BUNDLE="${BUILD_OUT}/DroidBridge.app"

APP_VERSION="${APP_VERSION}" BUILD_NUMBER="${BUILD_NUMBER}" "${APP_DIR}/build_app.sh" --release

MIN_OS="$(defaults read "${APP_BUNDLE}/Contents/Info.plist" LSMinimumSystemVersion 2>/dev/null || echo '26.0')"

echo "==> Preparing DMG staging directory: ${STAGE_DIR}"
rm -rf "${STAGE_DIR}" "${DMG_PATH}"
mkdir -p "${STAGE_DIR}/Licenses"

ditto "${APP_BUNDLE}" "${STAGE_DIR}/DroidBridge.app"
ln -s /Applications "${STAGE_DIR}/Applications"
cp -R "${APP_BUNDLE}/Contents/Resources/Licenses/." "${STAGE_DIR}/Licenses/"

cat > "${STAGE_DIR}/README_INSTALL.txt" <<EOF
DroidBridge ${APP_VERSION} (macOS USB Edition)
======================================

System Requirements
- Mac with Apple silicon (arm64)
- macOS ${MIN_OS} or later (matches bundled libmtp 1.1.23 and libusb 1.0.30 build targets)
- USB data cable connected to an unlocked Android device in File Transfer (MTP) mode
  (USB debugging does NOT need to be enabled)

Installation
1. Drag DroidBridge.app onto the Applications shortcut in this disk image.
2. This personal-use build is ad-hoc code signed only (not Developer ID signed or
   notarized by Apple). If macOS Gatekeeper prevents initial launch, Control-click
   DroidBridge.app in /Applications -> Open, or open System Settings ->
   Privacy & Security and click Open Anyway.

Known Limitations (USB Edition ${APP_VERSION})
- Download cancellation can incur an approximately 60-second native MediaTek/libmtp
  USB control timeout before session recovery completes (the UI stays responsive).
- Dragging folders directly from Android to external Finder windows is unsupported;
  drag folders into DroidBridge's Mac pane or use Save to Mac instead.

Open Source Licensing (LGPL-2.1-or-later)
- Bundles libmtp 1.1.23 and libusb 1.0.30 in DroidBridge.app/Contents/Frameworks/.
- Full license texts and notices are provided in Licenses/ and inside
  DroidBridge.app/Contents/Resources/Licenses/.
- Public redistribution requires compliance with LGPL-2.1 source availability and
  library replacement obligations.
EOF

echo "==> Creating ${DMG_PATH}..."
hdiutil create \
    -volname "DroidBridge ${APP_VERSION}" \
    -srcfolder "${STAGE_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

rm -rf "${STAGE_DIR}"

echo "==> Verifying DMG integrity and checksum..."
hdiutil verify "${DMG_PATH}"
ls -lh "${DMG_PATH}"
shasum -a 256 "${DMG_PATH}"
