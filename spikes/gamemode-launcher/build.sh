#!/bin/zsh
# Builds two throwaway launcher bundles for the Game Mode spike: variant A and variant B.
# Output: build/CS2 Launcher A.app, build/CS2 Launcher B.app (build/ is gitignored).
set -euo pipefail
cd "${0:A:h}"
mkdir -p build
swiftc -O main.swift -o build/launcher

for v in A B; do
  app="build/CS2 Launcher $v.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS"
  cp build/launcher "$app/Contents/MacOS/launcher"
  # The keys that make macOS treat the bundle as a game: category + Game Mode support
  # (LSSupportsGameMode on macOS 26+, GCSupportsGameMode on 14-15).
  cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.sleight.spike.cs2-launcher-$v</string>
  <key>CFBundleName</key><string>CS2 Launcher $v</string>
  <key>CFBundleExecutable</key><string>launcher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>LSSupportsGameMode</key><true/>
  <key>GCSupportsGameMode</key><true/>
  <key>SleightVariant</key><string>$v</string>
</dict>
</plist>
EOF
  codesign --force --sign - "$app"
done
ls -d build/*.app
