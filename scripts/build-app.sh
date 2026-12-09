#!/bin/bash
set -euo pipefail

LUMEN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$LUMEN_ROOT"
LUMEN_CONFIGURATION="${1:-debug}"
if [[ "$LUMEN_CONFIGURATION" != debug && "$LUMEN_CONFIGURATION" != release ]]; then
    echo "Usage: bash scripts/build-app.sh [debug|release]" >&2
    exit 2
fi
mkdir -p .build/module-cache
export CLANG_MODULE_CACHE_PATH="$LUMEN_ROOT/.build/module-cache"
LUMEN_SWIFT_FLAGS=(--scratch-path "$LUMEN_ROOT/.build" --cache-path "$LUMEN_ROOT/.build/cache" --config-path "$LUMEN_ROOT/.build/config")
if [[ "${LUMEN_SWIFTPM_DISABLE_SANDBOX:-0}" == 1 ]]; then
    LUMEN_SWIFT_FLAGS+=(--disable-sandbox)
fi
swift build -c "$LUMEN_CONFIGURATION" "${LUMEN_SWIFT_FLAGS[@]}" \
    -Xswiftc -module-cache-path -Xswiftc "$LUMEN_ROOT/.build/module-cache"
LUMEN_BIN_DIR="$(swift build -c "$LUMEN_CONFIGURATION" "${LUMEN_SWIFT_FLAGS[@]}" --show-bin-path)"
LUMEN_APP="$LUMEN_ROOT/build/Lumen.app"
if [[ ! -f Resources/AppIcon.icns || Resources/AppIcon.png -nt Resources/AppIcon.icns ]]; then
    bash scripts/build-icon.sh
fi
mkdir -p "$LUMEN_APP/Contents/MacOS" "$LUMEN_APP/Contents/Resources"
cp "$LUMEN_BIN_DIR/Lumen" "$LUMEN_APP/Contents/MacOS/Lumen"
cp Resources/Info.plist "$LUMEN_APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$LUMEN_APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$LUMEN_APP"
echo "Built: $LUMEN_APP"
