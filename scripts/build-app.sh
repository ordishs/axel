#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release --product Axel

BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/Axel.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/Axel" "$APP/Contents/MacOS/Axel"
cp Resources/Info.plist "$APP/Contents/Info.plist"

for bundle in "$BIN_DIR"/*.bundle; do
    [ -e "$bundle" ] || continue
    cp -R "$bundle" "$APP/Contents/Resources/"
done

IDENTITY="${AXEL_SIGN_IDENTITY:-}"

if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning | grep "Apple Development" | grep -v REVOKED | head -1 | awk -F'"' '{print $2}' || true)"
fi

if [ -z "$IDENTITY" ]; then
    echo "No signing identity found. Using ad-hoc signing: macOS forgets privacy grants after each rebuild." >&2
    IDENTITY="-"
fi

for bundle in "$APP"/Contents/Resources/*.bundle; do
    [ -e "$bundle" ] || continue
    codesign --force --sign "$IDENTITY" "$bundle"
done

codesign --force --options runtime --entitlements Resources/Axel.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "Built $APP signed as: $IDENTITY"

if [ "${1:-}" = "--install" ]; then
    DEST="$HOME/Applications/Axel.app"

    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"

    echo "Installed $DEST"
fi
