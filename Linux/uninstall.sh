#!/usr/bin/env bash
# Removes what install.sh installed. Keeps ~/.config/ascii-deep-space/ (settings and idle.conf).
set -u

BIN_DIR="$HOME/.local/bin"
DATA_DIR="$HOME/.local/share/ascii-deep-space"
APPS_DIR="$HOME/.local/share/applications"
AUTOSTART_DIR="$HOME/.config/autostart"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_NAME="ascii-deep-space-idle.service"

pkill -f "python3 $BIN_DIR/ascii-deep-space-tray$" 2>/dev/null || true
systemctl --user disable --now "$UNIT_NAME" 2>/dev/null || true

rm -f "$BIN_DIR/ascii-deep-space" \
      "$BIN_DIR/ascii-deep-space-idle" \
      "$DATA_DIR/ambient.m4a" \
      "$DATA_DIR/icon.png" \
      "$DATA_DIR/tray-icon.svg" \
      "$DATA_DIR/tray-icon-dark.svg" \
      "$APPS_DIR/ascii-deep-space.desktop" \
      "$BIN_DIR/ascii-deep-space-tray" \
      "$AUTOSTART_DIR/ascii-deep-space-tray.desktop" \
      "$UNIT_DIR/$UNIT_NAME"
rmdir "$DATA_DIR" 2>/dev/null || true

EXT_DIR="$HOME/.local/share/gnome-shell/extensions/ascii-deep-space@cbandeira.github.io"
rm -f "$EXT_DIR/metadata.json" "$EXT_DIR/extension.js"
rmdir "$EXT_DIR" 2>/dev/null || true

systemctl --user daemon-reload 2>/dev/null || true

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPS_DIR" 2>/dev/null || true
fi

echo "ASCII Deep Space removed."
echo "Kept: $HOME/.config/ascii-deep-space/ (settings.json and idle.conf). Delete it by hand if you want."
