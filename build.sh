#!/bin/bash
set -e

APP="Traple"
BUNDLE="build/$APP.app"
MACOS="$BUNDLE/Contents/MacOS"
RES="$BUNDLE/Contents/Resources"
# Where to install. Override for testing: INSTALL_DIR=/some/dir ./build.sh
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
REPO="$(cd "$(dirname "$0")" && pwd)"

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
# Record where this build came from so the app can update itself from source.
/usr/libexec/PlistBuddy -c "Add :TrapleRepoPath string $REPO" "$BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :TrapleBuildCommit string $(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo unknown)" "$BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$BUNDLE/Contents/PkgInfo"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$RES/AppIcon.icns"
fi

for f in Resources/*.json Resources/*.png; do
  [ -f "$f" ] && cp "$f" "$RES/"
done

echo "→ Signing with Traple Dev..."
codesign --force --deep --sign "Traple Dev" "$BUNDLE"

echo "→ Killing running instance..."
pkill -f "$INSTALL_DIR/$APP.app/Contents/MacOS/$APP" || true

echo "→ Installing..."
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP.app"
cp -r "$BUNDLE" "$INSTALL_DIR/"

echo ""
echo "✓ Done. Launching $APP..."
open "$INSTALL_DIR/$APP.app"
