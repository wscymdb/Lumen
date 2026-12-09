#!/bin/bash
set -euo pipefail
LUMEN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$LUMEN_ROOT"
LUMEN_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
LUMEN_ARCH="${1:-universal}"
case "$LUMEN_ARCH" in
    universal|arm64|x86_64) ;;
    *) echo "Usage: bash scripts/package-release.sh [universal|arm64|x86_64]" >&2; exit 2 ;;
esac
LUMEN_RELEASE_DIR="$LUMEN_ROOT/build/releases/v$LUMEN_VERSION"
LUMEN_BASENAME="Lumen-$LUMEN_VERSION-macOS-$LUMEN_ARCH"
mkdir -p "$LUMEN_RELEASE_DIR"
LUMEN_STAGING="$(mktemp -d "$LUMEN_RELEASE_DIR/.package.XXXXXX")"
trap 'rm -rf "$LUMEN_STAGING"' EXIT
LUMEN_APP_OUTPUT="$LUMEN_STAGING/Lumen.app" bash scripts/build-app.sh release "$LUMEN_ARCH"
cp Resources/Install.zh-CN.txt "$LUMEN_STAGING/Lumen.app/Contents/Resources/Install.zh-CN.txt"
codesign --force --sign - "$LUMEN_STAGING/Lumen.app"
codesign --verify --deep --strict "$LUMEN_STAGING/Lumen.app"
plutil -lint "$LUMEN_STAGING/Lumen.app/Contents/Info.plist"
lipo -info "$LUMEN_STAGING/Lumen.app/Contents/MacOS/Lumen"
if [[ "$LUMEN_ARCH" == universal ]]; then
    lipo "$LUMEN_STAGING/Lumen.app/Contents/MacOS/Lumen" -verify_arch arm64 x86_64
fi

# ZIP preserves the complete App bundle; no build tools are required by the recipient.
ditto -c -k --sequesterRsrc --keepParent "$LUMEN_STAGING/Lumen.app" "$LUMEN_RELEASE_DIR/$LUMEN_BASENAME.zip"
mkdir -p "$LUMEN_STAGING/dmg"
ditto "$LUMEN_STAGING/Lumen.app" "$LUMEN_STAGING/dmg/Lumen.app"
ln -s /Applications "$LUMEN_STAGING/dmg/Applications"
cp Resources/Install.zh-CN.txt "$LUMEN_STAGING/dmg/安装说明.txt"
hdiutil create -volname "Lumen $LUMEN_VERSION" -srcfolder "$LUMEN_STAGING/dmg" \
    -ov -format UDZO "$LUMEN_RELEASE_DIR/$LUMEN_BASENAME.dmg"
(
    cd "$LUMEN_RELEASE_DIR"
    shasum -a 256 "$LUMEN_BASENAME.dmg" "$LUMEN_BASENAME.zip" > "$LUMEN_BASENAME-SHA256.txt"
)
echo "Release files: $LUMEN_RELEASE_DIR"
