#!/bin/bash
# Builds and installs Volume Nanny's CLI daemon as a login launchd agent.
# For most users, scripts/install-app.sh (the menu bar app) is the better option.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="$HOME/Library/Application Support/VolumeNanny"
BIN_PATH="$INSTALL_DIR/volume-nanny"
CONFIG_DIR="$HOME/.config/volume-nanny"
CONFIG_PATH="$CONFIG_DIR/config.json"
LOG_PATH="$HOME/Library/Logs/volume-nanny.log"
CRASH_LOG_PATH="$HOME/Library/Logs/volume-nanny.err.log"
PLIST_LABEL="com.user.volumenanny"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "error: swiftc not found. Install Xcode Command Line Tools first:" >&2
  echo "  xcode-select --install" >&2
  exit 1
fi

echo "Building volume-nanny..."
mkdir -p "$ROOT_DIR/build"
swiftc -O "$ROOT_DIR/Sources/HVLCore.swift" "$ROOT_DIR/Sources/main.swift" -o "$ROOT_DIR/build/volume-nanny"

echo "Installing binary to $BIN_PATH"
mkdir -p "$INSTALL_DIR"
cp "$ROOT_DIR/build/volume-nanny" "$BIN_PATH"
chmod +x "$BIN_PATH"

mkdir -p "$CONFIG_DIR"
if [[ ! -f "$CONFIG_PATH" ]]; then
  echo ""
  echo "Detected output devices:"
  "$BIN_PATH" --list-devices | sed 's/^/  /'
  echo ""
  echo "No config found — writing a default at $CONFIG_PATH"
  echo "Edit \"limitHeadphoneJack\" / \"limitBuiltInSpeakers\" to control which outputs are capped."
  cp "$ROOT_DIR/config/config.default.json" "$CONFIG_PATH"
else
  echo "Existing config found at $CONFIG_PATH, leaving it as-is."
fi

echo "Generating launchd agent at $PLIST_PATH"
mkdir -p "$HOME/Library/LaunchAgents"
sed \
  -e "s|__BIN_PATH__|$BIN_PATH|g" \
  -e "s|__CONFIG_PATH__|$CONFIG_PATH|g" \
  -e "s|__CRASH_LOG_PATH__|$CRASH_LOG_PATH|g" \
  "$ROOT_DIR/launchd/com.user.volumenanny.plist.template" > "$PLIST_PATH"

if launchctl list "$PLIST_LABEL" >/dev/null 2>&1; then
  echo "Reloading existing agent..."
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
fi
launchctl load -w "$PLIST_PATH"

echo ""
echo "Installed and started. Logs: $LOG_PATH"
echo "Edit config at: $CONFIG_PATH (then run: launchctl kickstart -k gui/$(id -u)/$PLIST_LABEL)"
