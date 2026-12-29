#!/bin/bash
# Builds build/Pulse.app and signs it. With "install" also puts it into /Applications and starts it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Pulse"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
APP="$ROOT/build/$APP_NAME.app"

cd "$ROOT"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

# A fresh bundle every time: writing over a signed binary in place breaks its signature.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
    TARGET="$INSTALL_DIR/$APP_NAME.app"
    osascript -e "tell application id \"com.vbcherepanov.pulse\" to quit" >/dev/null 2>&1 || true
    rm -rf "$TARGET"
    ditto "$APP" "$TARGET"
    open "$TARGET"
    echo "Installed and started $TARGET"
fi
