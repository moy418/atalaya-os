#!/bin/sh
# Installs Atalaya Viewer for the current user: no sudo, nothing outside your home folder.
#   ./install.sh             install or update
#   ./install.sh --uninstall remove it
set -e
here=$(cd "$(dirname "$0")" && pwd)
bin="$HOME/.local/bin"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
icons="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps"

if [ "$1" = "--uninstall" ]; then
  rm -f "$bin/atalaya-viewer" "$apps/atalaya-viewer.desktop" "$icons/atalaya-viewer.png"
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$apps" 2>/dev/null || true
  echo "Atalaya Viewer removed. (Your paired computers stay in ~/.config/atalaya-viewer; delete that folder to forget them.)"
  exit 0
fi

mkdir -p "$bin" "$apps" "$icons"
install -m 755 "$here/Atalaya-Viewer" "$bin/atalaya-viewer"
install -m 644 "$here/atalaya-viewer.png" "$icons/atalaya-viewer.png"
cat > "$apps/atalaya-viewer.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Atalaya Viewer
GenericName=Remote desktop
GenericName[es]=Escritorio remoto
Comment=See and control your other computers
Comment[es]=Ve y controla tus otras computadoras
Exec=$bin/atalaya-viewer
Icon=atalaya-viewer
Terminal=false
Categories=Network;RemoteAccess;
Keywords=remote;desktop;vnc;atalaya;
StartupWMClass=atalaya-viewer
DESKTOP
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$apps" 2>/dev/null || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q "${icons%/512x512/apps}" 2>/dev/null || true

echo "Atalaya Viewer installed. Open it from your apps menu (search \"Atalaya\") or run: atalaya-viewer"
case ":$PATH:" in *":$bin:"*) ;; *) echo "Note: $bin isn't in your PATH; the menu entry still works." ;; esac
