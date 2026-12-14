#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_OUT="${APP_DIR}/build"
APP_BUNDLE="${BUILD_OUT}/DroidBridge.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICON_SRC="${APP_DIR}/Resources/AppIcon.icns"
ICON_GEN="${APP_DIR}/Resources/generate_app_icon.swift"

if [[ ! -f "${ICON_SRC}" && -f "${ICON_GEN}" ]]; then
    echo "==> Generating AppIcon.icns..."
    swift "${ICON_GEN}" "${ICON_SRC}"
fi

echo "==> Building DroidBridgeApp (arm64)..."
swift build --package-path "${APP_DIR}"

BIN_PATH="${APP_DIR}/.build/arm64-apple-macosx/debug/DroidBridge"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "error: built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/DroidBridge"
chmod +x "${MACOS_DIR}/DroidBridge"
if [[ -f "${ICON_SRC}" ]]; then
    cp "${ICON_SRC}" "${RESOURCES_DIR}/AppIcon.icns"
fi
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>DroidBridge</string>
    <key>CFBundleExecutable</key>
    <string>DroidBridge</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.droidbridge.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DroidBridge</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
            <key>UTTypeDescription</key>
            <string>DroidBridge Local Drag Batch</string>
            <key>UTTypeIdentifier</key>
            <string>com.droidbridge.macos.local-drag-batch</string>
        </dict>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
            <key>UTTypeDescription</key>
            <string>DroidBridge Remote Drag Batch</string>
            <key>UTTypeIdentifier</key>
            <string>com.droidbridge.macos.remote-drag-batch</string>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "==> Verification:"
file "${MACOS_DIR}/DroidBridge"
codesign -dv --verbose=2 "${APP_BUNDLE}" 2>&1 | grep -E "Identifier=|Format=|Signature=" || true
echo "Built: ${APP_BUNDLE}"
