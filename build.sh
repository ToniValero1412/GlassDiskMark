#!/bin/bash
# Compila GlassDiskMark para el sistema en el que se ejecuta:
#   macOS → build/GlassDiskMark.app (binario universal, sin Xcode: basta con las herramientas de línea de órdenes)
#   Linux → build/glassdiskmark-<versión>-linux-<arquitectura>.tar.gz (y .deb si hay dpkg-deb)
set -euo pipefail
cd "$(dirname "$0")"

case "$(uname -s)" in
    Darwin) exec packaging/macos/build.sh "$@" ;;
    Linux) exec packaging/linux/build.sh "$@" ;;
    *) echo "Sistema no admitido por build.sh: $(uname -s). En Windows, ver packaging/windows/README.md." >&2; exit 1 ;;
esac
