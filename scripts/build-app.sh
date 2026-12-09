#!/bin/bash
set -euo pipefail

LUMEN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$LUMEN_ROOT"
LUMEN_CONFIGURATION="${1:-debug}"
LUMEN_ARCH="${2:-native}"
if [[ "$LUMEN_CONFIGURATION" != debug && "$LUMEN_CONFIGURATION" != release ]]; then
    echo "Usage: bash scripts/build-app.sh [debug|release] [native|universal|arm64|x86_64]" >&2
    exit 2
fi
case "$LUMEN_ARCH" in
    native) LUMEN_ARCHES=(native) ;;
    universal) LUMEN_ARCHES=(arm64 x86_64) ;;
    arm64|x86_64) LUMEN_ARCHES=("$LUMEN_ARCH") ;;
    *) echo "Unsupported architecture: $LUMEN_ARCH" >&2; exit 2 ;;
esac
mkdir -p .build/module-cache
export CLANG_MODULE_CACHE_PATH="$LUMEN_ROOT/.build/module-cache"
LUMEN_SWIFT_FLAGS=(--scratch-path "$LUMEN_ROOT/.build" --cache-path "$LUMEN_ROOT/.build/cache" --config-path "$LUMEN_ROOT/.build/config")
if [[ "${LUMEN_SWIFTPM_DISABLE_SANDBOX:-0}" == 1 ]]; then
    LUMEN_SWIFT_FLAGS+=(--disable-sandbox)
fi
LUMEN_BINARIES=()
for LUMEN_TARGET_ARCH in "${LUMEN_ARCHES[@]}"; do
    LUMEN_TARGET_FLAGS=("${LUMEN_SWIFT_FLAGS[@]}")
    if [[ "$LUMEN_TARGET_ARCH" != native ]]; then
        LUMEN_TARGET_FLAGS+=(--arch "$LUMEN_TARGET_ARCH")
    fi
    swift build -c "$LUMEN_CONFIGURATION" "${LUMEN_TARGET_FLAGS[@]}" \
        -Xswiftc -module-cache-path -Xswiftc "$LUMEN_ROOT/.build/module-cache"
    LUMEN_BIN_DIR="$(swift build -c "$LUMEN_CONFIGURATION" "${LUMEN_TARGET_FLAGS[@]}" --show-bin-path)"
    LUMEN_BINARIES+=("$LUMEN_BIN_DIR/Lumen")
done
LUMEN_APP="${LUMEN_APP_OUTPUT:-$LUMEN_ROOT/build/Lumen.app}"
if [[ ! -f Resources/AppIcon.icns || Resources/AppIcon.png -nt Resources/AppIcon.icns ]]; then
    bash scripts/build-icon.sh
fi
mkdir -p "$(dirname "$LUMEN_APP")"
LUMEN_STAGING="$(mktemp -d "$(dirname "$LUMEN_APP")/.Lumen-build.XXXXXX")"
trap 'rm -rf "$LUMEN_STAGING"' EXIT
LUMEN_NEW_APP="$LUMEN_STAGING/Lumen.app"
mkdir -p "$LUMEN_NEW_APP/Contents/MacOS" "$LUMEN_NEW_APP/Contents/Resources"
if [[ "$LUMEN_ARCH" == universal ]]; then
    lipo -create "${LUMEN_BINARIES[@]}" -output "$LUMEN_NEW_APP/Contents/MacOS/Lumen"
else
    cp "${LUMEN_BINARIES[0]}" "$LUMEN_NEW_APP/Contents/MacOS/Lumen"
fi
if [[ "$LUMEN_CONFIGURATION" == release ]]; then
    strip -S "$LUMEN_NEW_APP/Contents/MacOS/Lumen"
fi
cp Resources/Info.plist "$LUMEN_NEW_APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$LUMEN_NEW_APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$LUMEN_NEW_APP"
codesign --verify --deep --strict "$LUMEN_NEW_APP"
# Replace the bundle without overwriting the executable of a currently running copy.
if [[ -e "$LUMEN_APP" ]]; then
    mv "$LUMEN_APP" "$LUMEN_STAGING/Previous.app"
fi
mv "$LUMEN_NEW_APP" "$LUMEN_APP"
echo "Built: $LUMEN_APP"
