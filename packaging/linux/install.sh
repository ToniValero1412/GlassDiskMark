#!/bin/bash
# Instala GlassDiskMark desde el .tar.gz, sin permisos de administrador.
#   ./install.sh               → en ~/.local (por defecto)
#   PREFIX=/usr/local ./install.sh   (con pkexec o como root) → para todos los usuarios
#   ./install.sh --uninstall   → lo quita
set -euo pipefail
cd "$(dirname "$0")"

PREFIX="${PREFIX:-$HOME/.local}"
ID=io.github.tonivalero1412.GlassDiskMark
FILES=(
    "bin/glassdiskmark"
    "bin/glassdiskmark-cli"
    "share/applications/$ID.desktop"
    "share/icons/hicolor/256x256/apps/$ID.png"
    "share/metainfo/$ID.metainfo.xml"
)

if [ "${1:-}" = "--uninstall" ]; then
    for file in "${FILES[@]}"; do rm -f "$PREFIX/$file"; done
    echo "GlassDiskMark desinstalado de $PREFIX"
else
    for file in "${FILES[@]}"; do
        mode=644
        [[ "$file" == bin/* ]] && mode=755
        install -Dm"$mode" "$file" "$PREFIX/$file"
    done
    echo "GlassDiskMark instalado en $PREFIX"
    case ":$PATH:" in
        *":$PREFIX/bin:"*) ;;
        *) echo "Aviso: $PREFIX/bin no está en el PATH; el menú de aplicaciones sí lo encontrará." ;;
    esac
fi

command -v update-desktop-database >/dev/null && update-desktop-database -q "$PREFIX/share/applications" || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t "$PREFIX/share/icons/hicolor" || true
