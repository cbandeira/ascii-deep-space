#!/usr/bin/env bash
# Removes what install.sh installed. Keeps ~/.config/ascii-reef/ (settings and idle.conf).
set -u

BIN_DIR="$HOME/.local/bin"
DATA_DIR="$HOME/.local/share/ascii-reef"
APPS_DIR="$HOME/.local/share/applications"
UNIT_DIR="$HOME/.config/systemd/user"
UNIT_NAME="ascii-reef-idle.service"

systemctl --user disable --now "$UNIT_NAME" 2>/dev/null || true

rm -f "$BIN_DIR/ascii-reef" \
      "$BIN_DIR/ascii-reef-idle" \
      "$DATA_DIR/ambient.m4a" \
      "$DATA_DIR/icon.png" \
      "$APPS_DIR/ascii-reef.desktop" \
      "$UNIT_DIR/$UNIT_NAME"
rmdir "$DATA_DIR" 2>/dev/null || true

systemctl --user daemon-reload 2>/dev/null || true

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPS_DIR" 2>/dev/null || true
fi

echo "ASCII Reef removed."
echo "Kept: $HOME/.config/ascii-reef/ (settings.json and idle.conf). Delete it by hand if you want."
