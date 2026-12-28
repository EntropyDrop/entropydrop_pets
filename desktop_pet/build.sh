#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="EntropyDropPets"
BUILD_DIR="$SCRIPT_DIR/build"
mkdir -p "$BUILD_DIR"
STAGE="$(mktemp -d "$BUILD_DIR/.assemble.XXXXXXXX")"
APP_DIR="$STAGE/${APP_NAME}.app"
# Only clean the private staging tree. A failed install may still contain a
# previous bundle, so leave that tree alone until the install has succeeded.
trap 'rm -rf "$STAGE"' EXIT

echo "[1/4] Preparing verified frontend bundle..."
cd "$ROOT"
SUMMARY="$(python3 scripts/web.py "$STAGE/web")"
read -r HASH MOTIONS BREEDS <<< "$SUMMARY"
REVISION="$(git rev-parse --short HEAD 2>/dev/null || printf source)+$HASH"

echo "[2/4] Checking the bundled paw icon..."
test -s "$SCRIPT_DIR/macos/AppIcon.icns"

echo "[3/4] Compiling native macOS Swift binary..."
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/web"

# Match the app's declared minimum even when building with a newer SDK.
MIN_OS="$(plutil -extract LSMinimumSystemVersion raw "$SCRIPT_DIR/macos/Info.plist")"
for ARCH in ${MAC_ARCHS:-$(uname -m)}; do
swiftc \
  -O \
  -target "${ARCH}-apple-macosx$MIN_OS" \
  -swift-version 5 \
  -framework Cocoa \
  -framework WebKit \
  -framework UniformTypeIdentifiers \
  -framework ServiceManagement \
  "$ROOT"/apple/*.swift "$SCRIPT_DIR"/macos/*.swift \
  -o "$STAGE/$APP_NAME-$ARCH"
done
lipo -create "$STAGE"/"$APP_NAME"-* -output "$APP_DIR/Contents/MacOS/$APP_NAME"

echo "[4/4] Assembling and ad-hoc signing ${APP_NAME}.app..."
cp "$SCRIPT_DIR/macos/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT/LICENSE" "$APP_DIR/Contents/Resources/LICENSE"
cp "$SCRIPT_DIR/macos/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp -R "$STAGE/web/." "$APP_DIR/Contents/Resources/web/"
test -s "$APP_DIR/Contents/Resources/web/editor.html"
test -s "$APP_DIR/Contents/Resources/web/pet.html"
python3 "$SCRIPT_DIR/package-app.py" stamp "$APP_DIR" "$REVISION" "$MOTIONS" "$BREEDS"
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

trap - EXIT
python3 "$SCRIPT_DIR/package-app.py" install "$STAGE"
rm -rf "$STAGE"
echo "Verified $BUILD_DIR/$APP_NAME.app ($REVISION, $BREEDS presets, $MOTIONS animations)"
