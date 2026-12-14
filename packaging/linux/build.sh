#!/bin/bash
# Compila GlassDiskMark para Linux y deja en build/:
#   glassdiskmark-<versión>-linux-<arquitectura>.tar.gz   (ventana GTK 4 + modo terminal + install.sh)
#   glassdiskmark_<versión>_<arquitectura>.deb             (si hay dpkg-deb)
# La biblioteca de Swift va dentro del ejecutable: en el equipo de destino solo hace falta GTK 4.
set -euo pipefail
cd "$(dirname "$0")/../.."

VERSION=$(sed -n 's/^public let appVersion = "\(.*\)"$/\1/p' Sources/GlassDiskMarkCore/Profiles.swift)
ARCH=$(uname -m)
ID=io.github.tonivalero1412.GlassDiskMark
NAME="glassdiskmark-$VERSION-linux-$ARCH"
STAGE="build/linux/$NAME"

swift build -c release --static-swift-stdlib --product glassdiskmark
swift build -c release --static-swift-stdlib --product glassdiskmark-cli
BIN=$(swift build -c release --static-swift-stdlib --show-bin-path)

rm -rf "$STAGE"
install -Dm755 "$BIN/glassdiskmark" "$STAGE/bin/glassdiskmark"
install -Dm755 "$BIN/glassdiskmark-cli" "$STAGE/bin/glassdiskmark-cli"
strip "$STAGE/bin/glassdiskmark" "$STAGE/bin/glassdiskmark-cli"
install -Dm644 "packaging/linux/$ID.desktop" "$STAGE/share/applications/$ID.desktop"
install -Dm644 docs/icon.png "$STAGE/share/icons/hicolor/256x256/apps/$ID.png"
install -Dm644 "packaging/linux/$ID.metainfo.xml" "$STAGE/share/metainfo/$ID.metainfo.xml"
install -Dm755 packaging/linux/install.sh "$STAGE/install.sh"
install -Dm644 LICENSE "$STAGE/LICENSE"

tar -C build/linux -czf "build/$NAME.tar.gz" "$NAME"
echo "OK: build/$NAME.tar.gz"

if command -v dpkg-deb >/dev/null; then
    case "$ARCH" in
        x86_64) DEB_ARCH=amd64 ;;
        aarch64) DEB_ARCH=arm64 ;;
        *) DEB_ARCH="$ARCH" ;;
    esac
    ROOT="build/linux/deb"
    rm -rf "$ROOT"
    mkdir -p "$ROOT/DEBIAN" "$ROOT/usr"
    cp -r "$STAGE/bin" "$STAGE/share" "$ROOT/usr/"
    # El paquete ya depende de GTK: el modo terminal es la misma aplicación con --cli (ahorra 50 MB).
    printf '#!/bin/sh\nexec /usr/bin/glassdiskmark --cli "$@"\n' > "$ROOT/usr/bin/glassdiskmark-cli"
    install -Dm644 LICENSE "$ROOT/usr/share/doc/glassdiskmark/copyright"
    cat > "$ROOT/DEBIAN/control" <<CONTROL
Package: glassdiskmark
Version: $VERSION
Architecture: $DEB_ARCH
Maintainer: ToniValero1412 <https://github.com/ToniValero1412/GlassDiskMark>
Depends: libgtk-4-1, libc6
Section: utils
Priority: optional
Homepage: https://github.com/ToniValero1412/GlassDiskMark
Description: Disk speed benchmark (sequential and random 4K tests)
 Measures the read and write speed of a disk with sequential and random
 tests, with and without a deep queue, bypassing the system cache.
 Includes a GTK 4 window (glassdiskmark) and a terminal mode (glassdiskmark-cli).
CONTROL
    dpkg-deb --build --root-owner-group "$ROOT" "build/glassdiskmark_${VERSION}_${DEB_ARCH}.deb" >/dev/null
    echo "OK: build/glassdiskmark_${VERSION}_${DEB_ARCH}.deb"
fi
