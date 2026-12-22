#!/bin/bash
# Builds PW Derivatives.app (universal), signs it, and installs it in /Applications.
# Output is also written to build.log beside this script.
cd "$(dirname "$0")"
exec > >(tee build.log) 2>&1
set -o pipefail
echo "=== PW Derivatives build · $(date) ==="
sw_vers | sed 's/^/   /'
xcrun swiftc --version 2>&1 | head -1 | sed 's/^/   /'

APP="build/PW Derivatives.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
  echo "--- compiling $ARCH"
  xcrun swiftc -O -swift-version 5 -parse-as-library -target $ARCH-apple-macos13.0 \
     -module-name PWDerivatives Sources/*.swift -o "build/PWDerivatives-$ARCH" || { echo "BUILD STOPPED ($ARCH)"; read -n1 -p "Press a key to close"; exit 1; }
done
lipo -create build/PWDerivatives-arm64 build/PWDerivatives-x86_64 -output "$APP/Contents/MacOS/PW Derivatives"

echo "--- compiling the Inbox helper"
INBOX="build/PW Derivatives Inbox.app"
mkdir -p "$INBOX/Contents/MacOS"
for ARCH in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -target $ARCH-apple-macos13.0 Inbox/Inbox.swift -o "build/Inbox-$ARCH" || { echo "BUILD STOPPED (Inbox $ARCH)"; read -n1 -p "Press a key to close"; exit 1; }
done
lipo -create build/Inbox-arm64 build/Inbox-x86_64 -output "$INBOX/Contents/MacOS/PW Derivatives Inbox"
cp Resources/Inbox-Info.plist "$INBOX/Contents/Info.plist"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "Resources/sRGB IEC61966-2.1.icc" "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

echo "--- signing"
ID=$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)".*/\1/')
if [ -n "$ID" ]; then
  echo "   using: $ID"
  codesign --force --options runtime --timestamp --sign "$ID" "$INBOX" || echo "   signing problem (Inbox)"
  codesign --force --options runtime --timestamp --sign "$ID" "$APP" || echo "   signing problem (see above)"
  if xcrun notarytool history --keychain-profile PWNotary >/dev/null 2>&1; then
    echo "--- notarising (a minute or two)"
    ditto -c -k --keepParent "$APP" build/notarise.zip
    xcrun notarytool submit build/notarise.zip --keychain-profile PWNotary --wait && xcrun stapler staple "$APP"
  else
    echo "   not notarised yet: run 'Set Up Notarisation.command' once to enable it"
  fi
else
  echo "   no Developer ID certificate found in the keychain; signing for this Mac only"
  codesign --force --sign - "$INBOX"
  codesign --force --sign - "$APP"
fi
codesign --verify --verbose "$APP" 2>&1 | sed 's/^/   /'

echo "--- installing"
DEST="/Applications/PW Derivatives.app"
if [ -d "$DEST" ]; then
  if [ -f "$DEST/Contents/Resources/Scripts/main.scpt" ] || [ -f "$DEST/Contents/Resources/droplet.rsrc" ]; then
    mv "$DEST" "/Applications/PW Derivatives (old script app).app" 2>/dev/null || rm -rf "$DEST"
  else
    rm -rf "$DEST"
  fi
fi
ditto "$APP" "$DEST" && echo "   installed: $DEST"
IDEST="/Applications/PW Derivatives Inbox.app"
rm -rf "$IDEST"; ditto "$INBOX" "$IDEST" && echo "   installed: $IDEST"
LRX="$HOME/Library/Application Support/Adobe/Lightroom/Export Actions"
mkdir -p "$LRX"
rm -f "$LRX/PW Derivatives Inbox"
ln -s "$IDEST" "$LRX/PW Derivatives Inbox" && echo "   added to Lightroom's After Export menu (restart Lightroom to see it)"
echo "=== BUILD OK ==="
open "$DEST"
