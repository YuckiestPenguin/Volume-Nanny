#!/bin/bash
# Stops and removes Volume Nanny's CLI launchd agent and binary.
# Config and logs are kept unless --purge is passed.
set -euo pipefail

PURGE=false
if [[ "${1:-}" == "--purge" ]]; then
  PURGE=true
fi

INSTALL_DIR="$HOME/Library/Application Support/VolumeNanny"
CONFIG_DIR="$HOME/.config/volume-nanny"
LOG_PATH="$HOME/Library/Logs/volume-nanny.log"
CRASH_LOG_PATH="$HOME/Library/Logs/volume-nanny.err.log"
PLIST_LABEL="com.user.volumenanny"
PLIST_PATH="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"

if [[ -f "$PLIST_PATH" ]]; then
  echo "Unloading launchd agent..."
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
else
  echo "No launchd agent found at $PLIST_PATH"
fi

echo "Removing installed binary..."
rm -rf "$INSTALL_DIR"

if $PURGE; then
  echo "Purging config and logs..."
  rm -rf "$CONFIG_DIR"
  rm -f "$LOG_PATH" "$CRASH_LOG_PATH"
else
  echo "Keeping config ($CONFIG_DIR) and logs. Re-run with --purge to remove those too."
fi

echo "Uninstalled."
