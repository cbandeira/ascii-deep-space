#!/usr/bin/env bash
# Builds a Debian package of ASCII Deep Space: build/ascii-deep-space_<version>_<arch>.deb
# Usage: Linux/build-deb.sh [version]   (default: 1.0.0)
# Needs the same build tools as install.sh (Swift, libsdl2-dev, libsdl2-ttf-dev)
# plus dpkg-deb. The package installs system-wide:
#   /usr/bin                        the saver, the idle launcher, the tray icon
#   /usr/share/ascii-deep-space     music and tray icons
#   /usr/lib/systemd/user           the idle launcher service, enabled for every user
#   /etc/xdg/autostart              the tray icon, started at login
#   /usr/share/gnome-shell          the lock extension, enabled by the tray's password option
set -euo pipefail

VERSION="${1:-1.0.0}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! command -v swift >/dev/null 2>&1; then
    ENV_FILE="${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/env.sh"
    if [ -f "$ENV_FILE" ]; then
        set +u
        # shellcheck disable=SC1090
        . "$ENV_FILE"
        set -u
    fi
fi
command -v swift >/dev/null 2>&1 || { echo "swift not found" >&2; exit 1; }
command -v dpkg-deb >/dev/null 2>&1 || { echo "dpkg-deb not found" >&2; exit 1; }

swift build -c release --static-swift-stdlib --product ascii-deep-space
BIN="$ROOT/.build/release/ascii-deep-space"
strip -o "$ROOT/.build/release/ascii-deep-space.stripped" "$BIN"

ARCH="$(dpkg --print-architecture)"
PKG="ascii-deep-space"
STAGE="$ROOT/build/deb/${PKG}_${VERSION}_${ARCH}"
rm -rf "$STAGE"
mkdir -p "$STAGE/DEBIAN"

# Programs
install -Dm755 "$ROOT/.build/release/ascii-deep-space.stripped" "$STAGE/usr/bin/ascii-deep-space"
install -Dm755 "$ROOT/Linux/ascii-deep-space-idle" "$STAGE/usr/bin/ascii-deep-space-idle"
install -Dm755 "$ROOT/Linux/ascii-deep-space-tray" "$STAGE/usr/bin/ascii-deep-space-tray"

# Data
DATA="$STAGE/usr/share/ascii-deep-space"
install -Dm644 "$ROOT/Resources/ambient.m4a" "$DATA/ambient.m4a"
install -Dm644 "$ROOT/Resources/icon.png" "$DATA/icon.png"
install -Dm644 "$ROOT/Resources/tray-icon.svg" "$DATA/tray-icon.svg"
install -Dm644 "$ROOT/Resources/tray-icon-dark.svg" "$DATA/tray-icon-dark.svg"
install -Dm644 "$ROOT/Resources/icon.png" "$STAGE/usr/share/icons/hicolor/256x256/apps/ascii-deep-space.png"

# GNOME Shell extension, enabled per user by the tray's password option
EXT="usr/share/gnome-shell/extensions/ascii-deep-space@cbandeira.github.io"
install -Dm644 "$ROOT/Linux/shell-extension/metadata.json" "$STAGE/$EXT/metadata.json"
install -Dm644 "$ROOT/Linux/shell-extension/extension.js" "$STAGE/$EXT/extension.js"

# Menu entry, tray autostart, user service
mkdir -p "$STAGE/usr/share/applications" "$STAGE/etc/xdg/autostart" "$STAGE/usr/lib/systemd/user"
sed "s|ICON_PATH|ascii-deep-space|" "$ROOT/Linux/ascii-deep-space.desktop" \
    > "$STAGE/usr/share/applications/ascii-deep-space.desktop"
sed -e "s|ICON_PATH|ascii-deep-space|" -e "s|BIN_PATH|/usr/bin/ascii-deep-space-tray|" \
    "$ROOT/Linux/ascii-deep-space-tray.desktop" > "$STAGE/etc/xdg/autostart/ascii-deep-space-tray.desktop"
sed "s|^ExecStart=.*|ExecStart=/usr/bin/ascii-deep-space-idle|" "$ROOT/Linux/ascii-deep-space-idle.service" \
    > "$STAGE/usr/lib/systemd/user/ascii-deep-space-idle.service"
chmod 644 "$STAGE"/usr/share/applications/*.desktop "$STAGE"/etc/xdg/autostart/*.desktop \
    "$STAGE"/usr/lib/systemd/user/*.service

# Docs
install -Dm644 "$ROOT/LICENSE" "$STAGE/usr/share/doc/$PKG/copyright"
install -Dm644 "$ROOT/README.md" "$STAGE/usr/share/doc/$PKG/README.md"

find "$STAGE" -type d -exec chmod 755 {} +

# Control files
SIZE="$(du -sk --exclude=DEBIAN "$STAGE" | cut -f1)"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG
Version: $VERSION
Architecture: $ARCH
Maintainer: cbandeira <cbandeira@users.noreply.github.com>
Installed-Size: $SIZE
Depends: libc6 (>= 2.39), libstdc++6, libgcc-s1, libsdl2-2.0-0, libsdl2-ttf-2.0-0, fonts-dejavu-core, libglib2.0-bin, procps, python3, python3-gi, gir1.2-gtk-3.0, gir1.2-ayatanaappindicator3-0.1
Recommends: mpv
Section: x11
Priority: optional
Homepage: https://github.com/cbandeira/ascii-deep-space
Description: space screen saver drawn in text characters
 A small living universe drawn in ASCII characters with a soft phosphor
 glow: a ringed gas giant, a solar system, a nebula, a black hole, a
 journey through deep space and a pair of binary stars. Starts on its own
 when a GNOME session goes idle, with a tray icon to set it up.
EOF

cat > "$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ] && command -v systemctl >/dev/null 2>&1; then
    # starts with every user's next graphical login
    systemctl --global enable ascii-deep-space-idle.service >/dev/null 2>&1 || true
fi
exit 0
EOF
cat > "$STAGE/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "remove" ] && command -v systemctl >/dev/null 2>&1; then
    systemctl --global disable ascii-deep-space-idle.service >/dev/null 2>&1 || true
fi
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postinst" "$STAGE/DEBIAN/prerm"

OUT="$ROOT/build/${PKG}_${VERSION}_${ARCH}.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
echo "$OUT"
