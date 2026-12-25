#!/usr/bin/env bash
# Builds ASCII Deep Space and installs it for the current user (no root needed,
# except for the apt packages listed below).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BIN_DIR="$HOME/.local/bin"
DATA_DIR="$HOME/.local/share/ascii-deep-space"
APPS_DIR="$HOME/.local/share/applications"
AUTOSTART_DIR="$HOME/.config/autostart"
UNIT_DIR="$HOME/.config/systemd/user"
CONF_DIR="$HOME/.config/ascii-deep-space"
UNIT_NAME="ascii-deep-space-idle.service"

# 1. Prerequisites
if ! command -v swift >/dev/null 2>&1; then
    ENV_FILE="${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/env.sh"
    if [ -f "$ENV_FILE" ]; then
        set +u
        # shellcheck disable=SC1090
        . "$ENV_FILE"
        set -u
        hash -r
    fi
fi
if ! command -v swift >/dev/null 2>&1; then
    echo "swift not found. Install Swift 6 with swiftly: https://www.swift.org/install/linux/" >&2
    exit 1
fi

if ! pkg-config --exists sdl2 SDL2_ttf; then
    echo "SDL2 development files missing. Install them with:" >&2
    echo "  sudo apt install libsdl2-dev libsdl2-ttf-dev" >&2
    exit 1
fi

command -v mpv >/dev/null 2>&1 || echo "warning: mpv not found (music will be silent). sudo apt install mpv" >&2
command -v gdbus >/dev/null 2>&1 || echo "warning: gdbus not found (idle launcher will not work). It comes with libglib2.0-bin" >&2
python3 -c "import gi; gi.require_version('AyatanaAppIndicator3', '0.1')" 2>/dev/null \
    || echo "warning: AyatanaAppIndicator3 not found (no tray icon). sudo apt install gir1.2-ayatanaappindicator3-0.1" >&2

# 2. Build
swift build -c release --static-swift-stdlib --product ascii-deep-space

BIN="$ROOT/.build/release/ascii-deep-space"
if [ ! -x "$BIN" ]; then
    echo "build output not found: $BIN" >&2
    exit 1
fi

# 3. Install files
install -Dm755 "$BIN" "$BIN_DIR/ascii-deep-space"
install -Dm755 "$ROOT/Linux/ascii-deep-space-idle" "$BIN_DIR/ascii-deep-space-idle"
install -Dm755 "$ROOT/Linux/ascii-deep-space-tray" "$BIN_DIR/ascii-deep-space-tray"
install -Dm644 "$ROOT/Resources/ambient.m4a" "$DATA_DIR/ambient.m4a"
install -Dm644 "$ROOT/Resources/icon.png" "$DATA_DIR/icon.png"
install -Dm644 "$ROOT/Resources/tray-icon.svg" "$DATA_DIR/tray-icon.svg"
install -Dm644 "$ROOT/Resources/tray-icon-dark.svg" "$DATA_DIR/tray-icon-dark.svg"

EXT_DIR="$HOME/.local/share/gnome-shell/extensions/ascii-deep-space@cbandeira.github.io"
install -Dm644 "$ROOT/Linux/shell-extension/metadata.json" "$EXT_DIR/metadata.json"
install -Dm644 "$ROOT/Linux/shell-extension/extension.js" "$EXT_DIR/extension.js"

mkdir -p "$APPS_DIR"
sed "s|ICON_PATH|$DATA_DIR/icon.png|" "$ROOT/Linux/ascii-deep-space.desktop" > "$APPS_DIR/ascii-deep-space.desktop"

install -Dm644 "$ROOT/Linux/ascii-deep-space-idle.service" "$UNIT_DIR/$UNIT_NAME"

mkdir -p "$AUTOSTART_DIR"
sed -e "s|ICON_PATH|$DATA_DIR/icon.png|" -e "s|BIN_PATH|$BIN_DIR/ascii-deep-space-tray|" \
    "$ROOT/Linux/ascii-deep-space-tray.desktop" > "$AUTOSTART_DIR/ascii-deep-space-tray.desktop"

# 4. Config (created only when missing; existing files are never touched)
mkdir -p "$CONF_DIR"
if [ ! -e "$CONF_DIR/idle.conf" ]; then
    cat > "$CONF_DIR/idle.conf" <<'EOF'
# ASCII Deep Space idle launcher. Shell syntax.
# Minutes of inactivity before the saver starts. 0 disables the launcher.
IDLE_MINUTES=5
# Extra arguments for ascii-deep-space, for example: --no-music or --scene ringed
#ASCII_DEEP_SPACE_ARGS="--no-music"
EOF
fi

# 5. Systemd user service
was_active=0
if systemctl --user is-active --quiet "$UNIT_NAME"; then
    was_active=1
fi
systemctl --user daemon-reload
systemctl --user enable --now "$UNIT_NAME"
if [ "$was_active" = 1 ]; then
    systemctl --user restart "$UNIT_NAME"
fi

# Tray icon: replace a running one, then start it here if there is a graphical session
pkill -f "python3 $BIN_DIR/ascii-deep-space-tray$" || true
sleep 1
if [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
    setsid -f "$BIN_DIR/ascii-deep-space-tray" >/dev/null 2>&1
fi

# Two idle launchers would start two savers at once
if systemctl --user is-enabled --quiet ascii-reef-idle.service 2>/dev/null; then
    echo "note: the ASCII Reef idle launcher is also enabled; both savers would start together." >&2
    echo "      Turn it off with: systemctl --user disable --now ascii-reef-idle.service" >&2
fi

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPS_DIR" || true
fi

# 6. Summary
echo
echo "ASCII Deep Space installed:"
echo "  binary:        $BIN_DIR/ascii-deep-space"
echo "  idle launcher: $BIN_DIR/ascii-deep-space-idle (service $UNIT_NAME)"
echo "  music and icon: $DATA_DIR/"
echo "  menu entry:    $APPS_DIR/ascii-deep-space.desktop"
echo "  tray icon:     $BIN_DIR/ascii-deep-space-tray (autostart: $AUTOSTART_DIR/ascii-deep-space-tray.desktop)"
echo "  idle config:   $CONF_DIR/idle.conf"
echo "  settings:      $CONF_DIR/settings.json (optional, not created)"
echo
echo "Test it:   ascii-deep-space --window"
echo "Logs:      journalctl --user -u ascii-deep-space-idle -f"
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo; echo "warning: $BIN_DIR is not on PATH. Add it to your shell profile." ;;
esac
