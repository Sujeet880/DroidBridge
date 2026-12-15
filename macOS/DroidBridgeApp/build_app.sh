#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_OUT="${APP_DIR}/build"
APP_BUNDLE="${BUILD_OUT}/DroidBridge.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
FRAMEWORKS_DIR="${CONTENTS_DIR}/Frameworks"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
LICENSES_DIR="${RESOURCES_DIR}/Licenses"
ICON_SRC="${APP_DIR}/Resources/AppIcon.icns"
ICON_GEN="${APP_DIR}/Resources/generate_app_icon.swift"

CONFIGURATION="${CONFIGURATION:-debug}"
if [[ "${CONFIGURATION}" == "release" ]]; then
    APP_VERSION="${APP_VERSION:-1.0.0}"
else
    APP_VERSION="${APP_VERSION:-1.1.0-w1-dev}"
fi
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_LIBS=0

for arg in "$@"; do
    case "${arg}" in
        --release)
            CONFIGURATION="release"
            BUNDLE_LIBS=1
            ;;
        --debug)
            CONFIGURATION="debug"
            ;;
        --bundle-libs)
            BUNDLE_LIBS=1
            ;;
        *)
            echo "Usage: $0 [--release|--debug] [--bundle-libs]" >&2
            exit 2
            ;;
    esac
done

if [[ "${CONFIGURATION}" == "release" ]]; then
    BUNDLE_LIBS=1
fi

if [[ ! -f "${ICON_SRC}" && -f "${ICON_GEN}" ]]; then
    echo "==> Generating AppIcon.icns..."
    swift "${ICON_GEN}" "${ICON_SRC}"
fi

echo "==> Building DroidBridgeApp (arm64, ${CONFIGURATION})..."
swift build --package-path "${APP_DIR}" -c "${CONFIGURATION}"

BIN_PATH="${APP_DIR}/.build/arm64-apple-macosx/${CONFIGURATION}/DroidBridge"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "error: built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

MIN_SYSTEM_VERSION="14.0"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/DroidBridge"
chmod 755 "${MACOS_DIR}/DroidBridge"
if [[ -f "${ICON_SRC}" ]]; then
    cp "${ICON_SRC}" "${RESOURCES_DIR}/AppIcon.icns"
fi
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

if [[ "${BUNDLE_LIBS}" -eq 1 ]]; then
    echo "==> Bundling non-system runtime dylibs and LGPL notices..."
    mkdir -p "${FRAMEWORKS_DIR}" "${LICENSES_DIR}"

    LIBMTP_DEP="$(otool -L "${MACOS_DIR}/DroidBridge" | awk '/libmtp.*\.dylib/{print $1; exit}')"
    if [[ -z "${LIBMTP_DEP}" || ! -f "${LIBMTP_DEP}" ]]; then
        LIBMTP_DEP="$(brew --prefix libmtp)/lib/libmtp.9.dylib"
    fi
    LIBMTP_REAL="$(cd "$(dirname "${LIBMTP_DEP}")" && pwd)/$(basename "${LIBMTP_DEP}")"
    if [[ -L "${LIBMTP_DEP}" ]]; then
        LIBMTP_TARGET="$(readlink "${LIBMTP_DEP}")"
        if [[ "${LIBMTP_TARGET}" != /* ]]; then
            LIBMTP_REAL="$(cd "$(dirname "${LIBMTP_DEP}")" && cd "$(dirname "${LIBMTP_TARGET}")" && pwd)/$(basename "${LIBMTP_TARGET}")"
        else
            LIBMTP_REAL="${LIBMTP_TARGET}"
        fi
    fi

    LIBUSB_DEP="$(otool -L "${LIBMTP_REAL}" | awk '/libusb.*\.dylib/{print $1; exit}')"
    if [[ -z "${LIBUSB_DEP}" || ! -f "${LIBUSB_DEP}" ]]; then
        LIBUSB_DEP="$(brew --prefix libusb)/lib/libusb-1.0.0.dylib"
    fi
    LIBUSB_REAL="${LIBUSB_DEP}"
    if [[ -L "${LIBUSB_DEP}" ]]; then
        LIBUSB_TARGET="$(readlink "${LIBUSB_DEP}")"
        if [[ "${LIBUSB_TARGET}" != /* ]]; then
            LIBUSB_REAL="$(cd "$(dirname "${LIBUSB_DEP}")" && cd "$(dirname "${LIBUSB_TARGET}")" && pwd)/$(basename "${LIBUSB_TARGET}")"
        else
            LIBUSB_REAL="${LIBUSB_TARGET}"
        fi
    fi

    cp -f "${LIBMTP_REAL}" "${FRAMEWORKS_DIR}/libmtp.9.dylib"
    cp -f "${LIBUSB_REAL}" "${FRAMEWORKS_DIR}/libusb-1.0.0.dylib"
    chmod 755 "${FRAMEWORKS_DIR}/libmtp.9.dylib" "${FRAMEWORKS_DIR}/libusb-1.0.0.dylib"

    # Determine actual highest minos across executable + bundled dylibs
    LIBMTP_MINOS="$(vtool -show-build "${FRAMEWORKS_DIR}/libmtp.9.dylib" | awk '/minos /{print $2; exit}')"
    LIBUSB_MINOS="$(vtool -show-build "${FRAMEWORKS_DIR}/libusb-1.0.0.dylib" | awk '/minos /{print $2; exit}')"
    EXEC_MINOS="$(vtool -show-build "${MACOS_DIR}/DroidBridge" | awk '/minos /{print $2; exit}')"
    MIN_SYSTEM_VERSION="$(printf '%s\n%s\n%s\n' "${EXEC_MINOS:-14.0}" "${LIBMTP_MINOS:-14.0}" "${LIBUSB_MINOS:-14.0}" | sort -V | tail -n 1)"

    # Relocate dylib IDs & dependencies cleanly
    install_name_tool -id "@rpath/libusb-1.0.0.dylib" "${FRAMEWORKS_DIR}/libusb-1.0.0.dylib"
    install_name_tool -id "@rpath/libmtp.9.dylib" "${FRAMEWORKS_DIR}/libmtp.9.dylib"
    install_name_tool -change "${LIBUSB_DEP}" "@loader_path/libusb-1.0.0.dylib" "${FRAMEWORKS_DIR}/libmtp.9.dylib"

    # Relocate executable link + rpaths cleanly (strip developer/Homebrew paths)
    install_name_tool -change "${LIBMTP_DEP}" "@rpath/libmtp.9.dylib" "${MACOS_DIR}/DroidBridge"
    while IFS= read -r existing_rpath; do
        [[ -z "${existing_rpath}" ]] && continue
        if [[ "${existing_rpath}" == /Library/Developer/* || "${existing_rpath}" == /opt/homebrew/* || "${existing_rpath}" == /Users/* ]]; then
            install_name_tool -delete_rpath "${existing_rpath}" "${MACOS_DIR}/DroidBridge"
        fi
    done < <(otool -l "${MACOS_DIR}/DroidBridge" | awk '/cmd LC_RPATH/{getline; getline; print $2}')
    if ! otool -l "${MACOS_DIR}/DroidBridge" | grep -q "@executable_path/../Frameworks"; then
        install_name_tool -add_rpath "@executable_path/../Frameworks" "${MACOS_DIR}/DroidBridge"
    fi

    # Bundle LGPL-2.1 license texts and written source-offer notice
    LIBMTP_PREFIX="$(brew --prefix libmtp)"
    LIBUSB_PREFIX="$(brew --prefix libusb)"
    LIBMTP_VER="$(pkg-config --modversion libmtp 2>/dev/null || echo '1.1.23')"
    LIBUSB_VER="$(pkg-config --modversion libusb-1.0 2>/dev/null || echo '1.0.30')"

    [[ -f "${LIBMTP_PREFIX}/COPYING" ]] && cp "${LIBMTP_PREFIX}/COPYING" "${LICENSES_DIR}/libmtp-COPYING.txt"
    [[ -f "${LIBUSB_PREFIX}/COPYING" ]] && cp "${LIBUSB_PREFIX}/COPYING" "${LICENSES_DIR}/libusb-COPYING.txt"

    cat > "${LICENSES_DIR}/THIRD_PARTY_NOTICES.txt" <<EOF
DroidBridge (${APP_VERSION}, macOS USB Edition)
Bundle Identifier: com.droidbridge.macos

This standalone application bundle includes the following third-party dynamic libraries
under the GNU Lesser General Public License v2.1 or later (LGPL-2.1-or-later):

1. libmtp ${LIBMTP_VER}
   - Homepage: https://libmtp.sourceforge.net/
   - License: GNU Lesser General Public License v2.1 or later (see libmtp-COPYING.txt)
   - Bundled path: DroidBridge.app/Contents/Frameworks/libmtp.9.dylib

2. libusb ${LIBUSB_VER}
   - Homepage: https://libusb.info/
   - License: GNU Lesser General Public License v2.1 or later (see libusb-COPYING.txt)
   - Bundled path: DroidBridge.app/Contents/Frameworks/libusb-1.0.0.dylib

LGPL-2.1 Redistribution & Library Replacement Notice:
- This personal-use DMG uses ad-hoc code signing only (not Apple Developer ID signed or notarized).
- Prior to any public redistribution, the distributor must fulfill all LGPL-2.1 Section 4/6
  obligations, including making exact corresponding library source code available (or providing
  a valid written offer alongside distribution), documenting user library replacement under
  Contents/Frameworks/, and preserving this license text.
EOF

    echo "==> Verifying portable dependency graph (otool -L)..."
    for target in "${MACOS_DIR}/DroidBridge" "${FRAMEWORKS_DIR}/libmtp.9.dylib" "${FRAMEWORKS_DIR}/libusb-1.0.0.dylib"; do
        if otool -L "${target}" | tail -n +2 | grep -E "(/opt/homebrew|/usr/local|/Library/Developer|/Users/)"; then
            echo "error: non-portable dependency found in ${target}" >&2
            exit 1
        fi
    done
fi

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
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
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_SYSTEM_VERSION}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>DroidBridge uses your local Wi-Fi network to discover and securely pair with your Android phone.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_droidbridge._tcp</string>
    </array>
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

echo "==> Ad-hoc signing ${APP_BUNDLE} (inside-out)..."
if [[ -d "${FRAMEWORKS_DIR}" ]]; then
    codesign --force --sign - "${FRAMEWORKS_DIR}/libusb-1.0.0.dylib"
    codesign --force --sign - "${FRAMEWORKS_DIR}/libmtp.9.dylib"
fi
codesign --force --sign - "${APP_BUNDLE}"

echo "==> Verification:"
plutil -lint "${CONTENTS_DIR}/Info.plist"
file "${MACOS_DIR}/DroidBridge"
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}" 2>&1
codesign -dv --verbose=2 "${APP_BUNDLE}" 2>&1 | grep -E "Identifier=|Format=|Signature=" || true
echo "LSMinimumSystemVersion: ${MIN_SYSTEM_VERSION}"
echo "Built: ${APP_BUNDLE}"
