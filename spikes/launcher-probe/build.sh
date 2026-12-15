#!/bin/zsh
# Builds the throwaway probe app for the 2e spikes: build/Sleight Probe.app (build/ is gitignored).
# A bundle of its own, signed ad hoc, so it has no permissions: like Sleight, it has no Screen
# Recording grant, and it gets its own notification permission.
set -euo pipefail
cd "${0:A:h}"
app="build/Sleight Probe.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 5 -O main.swift -o "$app/Contents/MacOS/probe"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.sleight.spike.probe</string>
  <key>CFBundleName</key><string>Sleight Probe</string>
  <key>CFBundleExecutable</key><string>probe</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$app"
echo "built $app"
