#!/bin/bash
set -e

APP="Traple"
BUNDLE="build/$APP.app"
MACOS="$BUNDLE/Contents/MacOS"
RES="$BUNDLE/Contents/Resources"

echo "→ Cleaning..."
rm -rf build
mkdir -p "$MACOS" "$RES"

echo "→ Compiling arm64..."
swiftc Sources/*.swift \
  -target arm64-apple-macos12.0 \
  -framework Cocoa -framework Carbon -framework ServiceManagement \
  -O -o /tmp/${APP}_arm64

echo "→ Compiling x86_64..."
swiftc Sources/*.swift \
  -target x86_64-apple-macos12.0 \
  -framework Cocoa -framework Carbon -framework ServiceManagement \
  -O -o /tmp/${APP}_x86_64

echo "→ Merging universal binary..."
lipo -create /tmp/${APP}_arm64 /tmp/${APP}_x86_64 -output "$MACOS/$APP"
rm /tmp/${APP}_arm64 /tmp/${APP}_x86_64

echo "→ Copying resources..."
cp Resources/Info.plist "$BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$BUNDLE/Contents/PkgInfo"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$RES/AppIcon.icns"
fi

for json in Resources/*.json; do
  [ -f "$json" ] && cp "$json" "$RES/"
done

echo "→ Signing with Traple Dev..."
codesign --force --deep --sign "Traple Dev" "$BUNDLE"

echo "→ Killing running instance..."
pkill -x $APP || true

echo "→ Installing..."
rm -rf /Applications/$APP.app
cp -r "$BUNDLE" /Applications/

echo ""
echo "✓ Done. Launching $APP..."
open /Applications/$APP.app
