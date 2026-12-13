#!/bin/bash
# Compila GlassDiskMark.app sin Xcode (solo con las herramientas de línea de comandos).
set -euo pipefail
cd "$(dirname "$0")"

APP=build/GlassDiskMark.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Binario universal: Apple Silicon (arm64) + Intel (x86_64).
mkdir -p build/obj
for ARCH in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$ARCH-apple-macosx15.0" \
        Sources/*.swift -o "build/obj/GlassDiskMark-$ARCH"
done
lipo -create build/obj/GlassDiskMark-arm64 build/obj/GlassDiskMark-x86_64 \
    -output "$APP/Contents/MacOS/GlassDiskMark"

cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
    rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
    swiftc -O tools/make_icon.swift -o build/make_icon
    build/make_icon build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "OK: $APP"
