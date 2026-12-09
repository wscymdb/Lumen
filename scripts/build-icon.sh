#!/bin/bash
set -euo pipefail
LUMEN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$LUMEN_ROOT"
LUMEN_ICONSET="$LUMEN_ROOT/.build/AppIcon.iconset"
mkdir -p "$LUMEN_ICONSET"
for LUMEN_SIZE in 16 32 128 256 512; do
    sips -z "$LUMEN_SIZE" "$LUMEN_SIZE" Resources/AppIcon.png \
        --out "$LUMEN_ICONSET/icon_${LUMEN_SIZE}x${LUMEN_SIZE}.png" >/dev/null
    LUMEN_RETINA_SIZE=$((LUMEN_SIZE * 2))
    sips -z "$LUMEN_RETINA_SIZE" "$LUMEN_RETINA_SIZE" Resources/AppIcon.png \
        --out "$LUMEN_ICONSET/icon_${LUMEN_SIZE}x${LUMEN_SIZE}@2x.png" >/dev/null
done
swift -module-cache-path "$LUMEN_ROOT/.build/module-cache" scripts/package-icon.swift \
    "$LUMEN_ICONSET" "$LUMEN_ROOT/Resources/AppIcon.icns"
echo "Built: Resources/AppIcon.icns"
