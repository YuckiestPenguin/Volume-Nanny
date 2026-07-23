#!/bin/bash
# Builds VolumeNanny.app and zips it into build/ for a GitHub Release.
# Usage: scripts/package-release.sh 1.0.0
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:?Usage: scripts/package-release.sh <version, e.g. 1.0.0>}"
APP_NAME="VolumeNanny"
ZIP_NAME="VolumeNanny-${VERSION}.zip"

"$ROOT_DIR/scripts/build-app.sh"

cd "$ROOT_DIR/build"
rm -f "$ZIP_NAME"
# ditto (not zip) preserves the code signature and resource fork data correctly.
ditto -c -k --sequesterRsrc --keepParent "$APP_NAME.app" "$ZIP_NAME"

SHA256=$(shasum -a 256 "$ZIP_NAME" | awk '{print $1}')

echo ""
echo "Packaged: $ROOT_DIR/build/$ZIP_NAME"
echo "SHA256:   $SHA256"
