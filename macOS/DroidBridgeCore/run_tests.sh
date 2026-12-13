#!/usr/bin/env bash
set -euo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Building DroidBridgeCore (arm64)..."
swift build --package-path "${PKG_DIR}"

echo "==> Running DroidBridgeTransfer unit tests..."
swift test --package-path "${PKG_DIR}" \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks
