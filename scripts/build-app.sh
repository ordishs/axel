#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

MODE="${1:-}"

swift build -c release --product Axel

BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/Axel.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/Axel" "$APP/Contents/MacOS/Axel"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp ACKNOWLEDGEMENTS.md "$APP/Contents/Resources/ACKNOWLEDGEMENTS.md"

for bundle in "$BIN_DIR"/*.bundle; do
    [ -e "$bundle" ] || continue
    cp -R "$bundle" "$APP/Contents/Resources/"
done

IDENTITY="${AXEL_SIGN_IDENTITY:-}"

SIGN_OPTIONS=()

if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep -v REVOKED | head -1 | awk '{print $2}' || true)"
fi

if [ "$MODE" = "--release" ]; then
    if [ -z "$IDENTITY" ]; then
        echo "A release build needs a Developer ID Application identity." >&2
        exit 1
    fi

    SIGN_OPTIONS=(--timestamp)
fi

if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning | grep "Apple Development" | grep -v REVOKED | head -1 | awk -F'"' '{print $2}' || true)"
fi

if [ -z "$IDENTITY" ]; then
    echo "No signing identity found. Using ad-hoc signing: macOS forgets privacy grants after each rebuild." >&2
    IDENTITY="-"
fi

for bundle in "$APP"/Contents/Resources/*.bundle; do
    [ -e "$bundle" ] || continue
    codesign --force ${SIGN_OPTIONS[@]+"${SIGN_OPTIONS[@]}"} --sign "$IDENTITY" "$bundle"
done

codesign --force ${SIGN_OPTIONS[@]+"${SIGN_OPTIONS[@]}"} --options runtime --entitlements Resources/Axel.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "Built $APP signed as: $IDENTITY"

if [ "$MODE" = "--release" ]; then
    VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
    DMG="build/Axel-$VERSION.dmg"

    if [ -n "${AXEL_NOTARY_PROFILE:-}" ]; then
        ZIP="$(mktemp -d)/Axel.zip"

        ditto -c -k --keepParent "$APP" "$ZIP"
        xcrun notarytool submit "$ZIP" --keychain-profile "$AXEL_NOTARY_PROFILE" --wait
        xcrun stapler staple "$APP"
        rm -rf "$(dirname "$ZIP")"
    fi

    STAGE="$(mktemp -d)"

    cp -R "$APP" "$STAGE/Axel.app"
    ln -s /Applications "$STAGE/Applications"

    rm -f "$DMG"
    hdiutil create -volname "Axel" -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
    rm -rf "$STAGE"

    codesign --force --timestamp --sign "$IDENTITY" "$DMG"
    codesign --verify --strict --verbose=2 "$DMG"

    if [ -n "${AXEL_NOTARY_PROFILE:-}" ]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$AXEL_NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
        spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

        echo "Notarized $DMG"
    else
        echo "Built $DMG. It is not notarized: set AXEL_NOTARY_PROFILE to a notarytool keychain profile."
    fi
fi

if [ "$MODE" = "--install" ]; then
    DEST="/Applications/Axel.app"

    rm -rf "$DEST"
    cp -R "$APP" "$DEST"

    echo "Installed $DEST"
fi
