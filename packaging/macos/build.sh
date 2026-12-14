#!/bin/bash
# Compila GlassDiskMark.app sin Xcode (solo con las herramientas de línea de órdenes de Apple).
set -euo pipefail
cd "$(dirname "$0")/../.."

APP=build/GlassDiskMark.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Binario universal: Apple Silicon (arm64) + Intel (x86_64).
BINARIES=()
for ARCH in arm64 x86_64; do
    TRIPLE="$ARCH-apple-macosx15.0"
    swift build -c release --triple "$TRIPLE" --product GlassDiskMark
    BINARIES+=("$(swift build -c release --triple "$TRIPLE" --show-bin-path)/GlassDiskMark")
done
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/GlassDiskMark"

cp packaging/macos/Info.plist "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
    rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
    swiftc -O packaging/macos/make_icon.swift -o build/make_icon
    build/make_icon build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "OK: $APP"
