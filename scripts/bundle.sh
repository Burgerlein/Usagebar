#!/bin/bash
# Builds Usagebar.app (release) in the package root.
# Signed with $USAGEBAR_SIGN_IDENTITY if set (stable identity: macOS keeps approvals such as autostart across
# rebuilds), else ad-hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="Usagebar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Usagebar" "$APP/Contents/MacOS/Usagebar"
# SwiftPM resource bundles (prices.json) must sit next to the executable's bundle resources.
for bundle in "$BIN_DIR"/*.bundle; do
    [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Usagebar</string>
    <key>CFBundleIdentifier</key><string>local.usagebar</string>
    <key>CFBundleName</key><string>Usagebar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [ -n "${USAGEBAR_SIGN_IDENTITY:-}" ]; then
    codesign --force --deep --options runtime --timestamp=none -s "$USAGEBAR_SIGN_IDENTITY" "$APP"
else
    codesign --force --deep -s - "$APP"
    echo "Ad-hoc signed. Set USAGEBAR_SIGN_IDENTITY (see 'security find-identity -v -p codesigning') for a stable signature."
fi
echo "Built $APP"
