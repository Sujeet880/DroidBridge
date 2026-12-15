#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BUNDLE="${APP_DIR}/build/DroidBridge.app"

REBUILD=0
for arg in "$@"; do
    case "${arg}" in
        --rebuild)
            REBUILD=1
            ;;
        *)
            echo "Usage: $0 [--rebuild]" >&2
            exit 2
            ;;
    esac
done

if [[ "${REBUILD}" -eq 1 || ! -d "${APP_BUNDLE}" ]]; then
    "${APP_DIR}/build_app.sh"
fi

# Stop any running DroidBridge instance (e.g. USB v1.0.2 from /Applications or an older dev build)
# cleanly so the W1 development bundle owns the session without replacing /Applications/DroidBridge.app.
PIDS="$(pgrep -x DroidBridge || true)"
if [[ -n "${PIDS}" ]]; then
    echo "==> Stopping existing DroidBridge process(es): ${PIDS}"
    kill ${PIDS} 2>/dev/null || true
    sleep 1
fi

DEV_VERSION="$(defaults read "${APP_BUNDLE}/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo unknown)"
echo "==> Launching W1 development build (${DEV_VERSION}): ${APP_BUNDLE}"
open -n "${APP_BUNDLE}"
sleep 1
pgrep -fl "${APP_BUNDLE}/Contents/MacOS/DroidBridge" || true
