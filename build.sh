#!/bin/zsh
# Builds UsageBar.app into ~/Applications.
set -e
cd "$(dirname "$0")"
APP="$HOME/Applications/UsageBar.app"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -import-objc-header Bridge.h main.swift -o "$APP/Contents/MacOS/UsageBar"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.usagebar</string>
  <key>CFBundleName</key><string>UsageBar</string>
  <key>CFBundleExecutable</key><string>UsageBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force -s - "$APP"
echo "Built $APP"
