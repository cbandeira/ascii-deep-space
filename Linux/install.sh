#!/usr/bin/env bash
# Builds ASCII Reef and installs it for the current user (no root needed,
# except for the apt packages listed below).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BIN_DIR="$HOME/.local/bin"
DATA_DIR="$HOME/.local/share/ascii-reef"
APPS_DIR="$HOME/.local/share/applications"
UNIT_DIR="$HOME/.config/systemd/user"
CONF_DIR="$HOME/.config/ascii-reef"
UNIT_NAME="ascii-reef-idle.service"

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

# 2. Build
swift build -c release --static-swift-stdlib

BIN="$ROOT/.build/release/ascii-reef"
if [ ! -x "$BIN" ]; then
    echo "build output not found: $BIN" >&2
    exit 1
fi

# 3. Install files
install -Dm755 "$BIN" "$BIN_DIR/ascii-reef"
install -Dm755 "$ROOT/Linux/ascii-reef-idle" "$BIN_DIR/ascii-reef-idle"
install -Dm644 "$ROOT/Resources/ambient.m4a" "$DATA_DIR/ambient.m4a"
install -Dm644 "$ROOT/Resources/thumbnail.png" "$DATA_DIR/icon.png"

mkdir -p "$APPS_DIR"
sed "s|ICON_PATH|$DATA_DIR/icon.png|" "$ROOT/Linux/ascii-reef.desktop" > "$APPS_DIR/ascii-reef.desktop"

install -Dm644 "$ROOT/Linux/ascii-reef-idle.service" "$UNIT_DIR/$UNIT_NAME"

# 4. Config (created only when missing; existing files are never touched)
mkdir -p "$CONF_DIR"
if [ ! -e "$CONF_DIR/idle.conf" ]; then
    cat > "$CONF_DIR/idle.conf" <<'EOF'
# ASCII Reef idle launcher. Shell syntax.
# Minutes of inactivity before the saver starts. 0 disables the launcher.
IDLE_MINUTES=5
# Extra arguments for ascii-reef, for example: --no-music or --scene reef
#ASCII_REEF_ARGS="--no-music"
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

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPS_DIR" || true
fi

# 6. Summary
echo
echo "ASCII Reef installed:"
echo "  binary:        $BIN_DIR/ascii-reef"
echo "  idle launcher: $BIN_DIR/ascii-reef-idle (service $UNIT_NAME)"
echo "  music and icon: $DATA_DIR/"
echo "  menu entry:    $APPS_DIR/ascii-reef.desktop"
echo "  idle config:   $CONF_DIR/idle.conf"
echo "  settings:      $CONF_DIR/settings.json (optional, not created)"
echo
echo "Test it:   ascii-reef --window"
echo "Logs:      journalctl --user -u ascii-reef-idle -f"
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) echo; echo "warning: $BIN_DIR is not on PATH. Add it to your shell profile." ;;
esac
