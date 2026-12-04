#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
CANVAS_CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/canvas"

echo "==> Checking dependencies..."
for cmd in gcc make wayland-scanner jq hyprctl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing required command: $cmd" >&2
    exit 1
  fi
done

if ! command -v canvasd >/dev/null 2>&1 && [[ ! -x "$HOME/.local/bin/canvasd" ]]; then
  echo "==> Installing zyrophix/hyprland-canvas via uv..."
  if ! command -v uv >/dev/null 2>&1; then
    echo "uv not found. Install uv first (e.g. 'omarchy pkg add uv') and re-run." >&2
    exit 1
  fi
  uv tool install git+https://github.com/zyrophix/hyprland-canvas.git
fi

echo "==> Building canvas-scroll-catcher..."
make -C "$REPO_DIR/canvas-scroll-catcher" clean all

echo "==> Installing binaries to $BIN_DIR..."
mkdir -p "$BIN_DIR"
install -Dm755 "$REPO_DIR/canvas-scroll-catcher/canvas-scroll-catcher" "$BIN_DIR/canvas-scroll-catcher"
install -Dm755 "$REPO_DIR/bin/workspace-layout-toggle" "$BIN_DIR/workspace-layout-toggle"

echo "==> Installing hyprland-canvas config to $CANVAS_CFG_DIR/config.yml..."
mkdir -p "$CANVAS_CFG_DIR"
if [[ ! -f "$CANVAS_CFG_DIR/config.yml" ]]; then
  install -Dm644 "$REPO_DIR/config/canvas/config.yml" "$CANVAS_CFG_DIR/config.yml"
else
  echo "    (skipped: $CANVAS_CFG_DIR/config.yml already exists)"
fi

echo "==> Installing drop-in Hyprland Lua modules to $HYPR_DIR..."
mkdir -p "$HYPR_DIR"
install -Dm644 "$REPO_DIR/config/hypr/canvas-bindings.lua"  "$HYPR_DIR/canvas-bindings.lua"
install -Dm644 "$REPO_DIR/config/hypr/canvas-gestures.lua"  "$HYPR_DIR/canvas-gestures.lua"
install -Dm644 "$REPO_DIR/config/hypr/canvas-autostart.lua" "$HYPR_DIR/canvas-autostart.lua"

cat <<'EOF'

Done! Add these three lines to your Omarchy Hyprland config:

  1. ~/.config/hypr/autostart.lua:
       dofile(os.getenv("HOME") .. "/.config/hypr/canvas-autostart.lua")

  2. ~/.config/hypr/bindings.lua:
       dofile(os.getenv("HOME") .. "/.config/hypr/canvas-bindings.lua")

  3. ~/.config/hypr/input.lua (optional, for 3-finger swipes; set omarchy_default_gestures = false in hyprland.lua):
       dofile(os.getenv("HOME") .. "/.config/hypr/canvas-gestures.lua")

Then reload Hyprland and start the daemons for the current session:
  hyprctl reload && hyprctl configerrors
  hyprctl eval 'hl.exec_cmd(os.getenv("HOME") .. "/.local/bin/canvasd")'
  hyprctl eval 'hl.exec_cmd(os.getenv("HOME") .. "/.local/bin/canvas-scroll-catcher")'
EOF
