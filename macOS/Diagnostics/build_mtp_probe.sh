#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${SCRIPT_DIR}/build"
OUT_BIN="${BUILD_DIR}/mtp-probe"
SRC_FILE="${SCRIPT_DIR}/mtp_probe.c"

mkdir -p "${BUILD_DIR}"

if ! command -v pkg-config >/dev/null 2>&1; then
    echo "error: pkg-config is required (brew install pkgconf)" >&2
    exit 1
fi

CFLAGS_MTP="$(pkg-config --cflags libmtp)"
LIBS_MTP="$(pkg-config --libs libmtp)"

# shellcheck disable=SC2086
clang -arch arm64 -Wall -Wextra -Werror -O2 \
    ${CFLAGS_MTP} \
    "${SRC_FILE}" \
    ${LIBS_MTP} \
    -o "${OUT_BIN}"

echo "Built: ${OUT_BIN}"
file "${OUT_BIN}"
otool -L "${OUT_BIN}"
