#!/bin/bash
# Builds my-wm and packages it as a signed app at build/my-wm.app.
# Signs with the "my-wm-dev" certificate; override with SIGN_IDENTITY.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${SIGN_IDENTITY:-my-wm-dev}"
APP="build/my-wm.app"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/my-wm" "$APP/Contents/MacOS/my-wm"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.my-wm</string>
    <key>CFBundleName</key><string>my-wm</string>
    <key>CFBundleExecutable</key><string>my-wm</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

IDENTITIES="$(security find-identity -p codesigning)"
if [[ "$IDENTITIES" != *"\"$IDENTITY\""* ]]; then
    echo "warning: no '$IDENTITY' certificate; signing ad hoc." >&2
    echo "         Accessibility permission may be lost on each rebuild." >&2
    IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" "$APP"
echo "Built $APP"
