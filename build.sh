#!/bin/bash
set -e

APP="Traple"

# Fail early (before compiling) if the signing identity is missing.
if ! security find-identity -v -p codesigning | grep -q '"Traple Dev"'; then
  echo "✗ No valid \"Traple Dev\" code-signing identity in your keychain." >&2
  echo "  Certificates don't sync between Macs. Create it once on this Mac with:" >&2
  echo "    tools/make-cert.sh" >&2
  echo "  (details: README, Setup). Then re-run ./build.sh." >&2
  exit 1
fi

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
# Record which commit this build is, so the app can check GitHub for newer
# ones. Only a clean build of main counts; anything else is stamped "dev" and
# does not self-update.
STAMP=dev
if [ "$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "main" ] \
   && [ -z "$(git -C "$REPO" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
  STAMP="$(git -C "$REPO" rev-parse HEAD)"
fi
/usr/libexec/PlistBuddy -c "Add :TrapleBuildCommit string $STAMP" "$BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$BUNDLE/Contents/PkgInfo"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$RES/AppIcon.icns"
fi

for f in Resources/*.json Resources/*.png; do
  [ -f "$f" ] && cp "$f" "$RES/"
done

# The updater's signature check ships inside the (signed) app.
cp Resources/release_signers "$RES/"
cp tools/verified-checkout.sh "$RES/"

echo "→ Signing with Traple Dev..."
# Hardened runtime: without it another program could load its own code into
# Traple and use its Accessibility permission to read keystrokes. No
# entitlements, so nothing is exempted. The signing identity is unchanged, so
# the Accessibility grant survives.
codesign --force --deep --options runtime --sign "Traple Dev" "$BUNDLE"
codesign --verify --strict "$BUNDLE"
if ! codesign -dv "$BUNDLE" 2>&1 | grep -q 'flags=.*runtime'; then
  echo "✗ Hardened runtime is missing from the signature." >&2
  exit 1
fi

echo "→ Killing running instance..."
# -a: also match ancestors. When the app updates itself, this script is its
# child, and pkill skips ancestors by default, which left the old app running.
pkill -a -f "$INSTALL_DIR/$APP.app/Contents/MacOS/$APP" || true

echo "→ Installing..."
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP.app"
cp -r "$BUNDLE" "$INSTALL_DIR/"

echo ""
echo "✓ Done. Launching $APP..."
open "$INSTALL_DIR/$APP.app"
