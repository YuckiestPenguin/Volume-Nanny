#!/bin/bash
# Builds VolumeNanny.app, installs it to /Applications, stops the
# old CLI+launchd daemon (if present) so there's a single source of truth,
# and launches the app.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="VolumeNanny"
DEST="/Applications/$APP_NAME.app"
PLIST_LABEL="com.user.volumenanny"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"

"$ROOT_DIR/scripts/build-app.sh"

if pgrep -f "$DEST/Contents/MacOS/$APP_NAME" >/dev/null 2>&1; then
  echo "Quitting running instance..."
  pkill -f "$DEST/Contents/MacOS/$APP_NAME" 2>/dev/null || true
  sleep 1
fi

if [[ -f "$PLIST_PATH" ]]; then
  echo "Stopping old CLI daemon (launchd agent)..."
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
fi

echo "Installing to $DEST"
rm -rf "$DEST"
cp -R "$ROOT_DIR/build/$APP_NAME.app" "$DEST"

echo "Launching..."
open "$DEST"

echo ""
echo "Installed. Look for the Volume Nanny icon in the menu bar."
echo "It registers itself as a login item on first launch (toggle from the menu if you want to change that)."
