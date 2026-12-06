#!/bin/bash
# Builds Hearthmind.app from main.swift.
#   ./build.sh                      -> ~/Applications/Hearthmind.app
#   HM_APP_OUT=/path/X.app ./build.sh -> custom location (used by the installer and CI)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${HM_VERSION:-$(git describe --tags --always 2>/dev/null | sed 's/^v//' || echo 0.0.0)}"
OUT="${HM_APP_OUT:-$HOME/Applications/Hearthmind.app}"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/hearthmind-build.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT
APP="$BUILD/Hearthmind.app"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
nice -n 10 xcrun swiftc -O -target arm64-apple-macos14 -o "$APP/Contents/MacOS/Hearthmind" main.swift
cp AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Hearthmind</string>
  <key>CFBundleDisplayName</key><string>Hearthmind</string>
  <key>CFBundleIdentifier</key><string>io.github.k-one-e.hearthmind</string>
  <key>CFBundleExecutable</key><string>Hearthmind</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Voice input in the chat.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force -s - "$APP" 2>/dev/null

mkdir -p "$(dirname "$OUT")"
rm -rf "$OUT"
ditto "$APP" "$OUT"
echo "built $OUT ($VERSION)"
