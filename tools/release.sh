#!/bin/bash
# Builds a Sleight release: the Release app, checked, inside a dmg (docs/decisions.md, 4C-1 … 4C-4).
#
#   bash tools/release.sh
#
# Output goes to build/release/ (gitignored): Sleight-<version>.dmg and its SHA-256.
# It refuses to make a dmg if any check fails, so a bad build never gets as far as a file to upload.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/release"
DERIVED="$OUT/DerivedData"
APP="$DERIVED/Build/Products/Release/Sleight.app"
IDENTITY="Sleight Dev"   # the certificate in docs/signing.md

fail() { echo "✗ $*" >&2; exit 1; }
ok()   { echo "✓ $*"; }

# A release should match a commit, so the source on GitHub is what's in the dmg.
# Only a warning: the script is also run while preparing a release.
if [ -n "$(git status --porcelain)" ]; then
  echo "! Uncommitted changes: this dmg won't match any commit."
fi

echo "Running the unit tests…"
xcodebuild -scheme Sleight test -quiet >/dev/null 2>&1 \
  || fail "Unit tests failed. Run: xcodebuild -scheme Sleight test"
ok "Unit tests pass"

echo "Building Release…"
rm -rf "$OUT"
mkdir -p "$OUT"
xcodebuild -scheme Sleight -configuration Release -derivedDataPath "$DERIVED" build -quiet \
  >"$OUT/build.log" 2>&1 || fail "Release build failed. Log: $OUT/build.log"
ok "Release build"

# The checks, for the app and both helpers it carries in Contents/Helpers.
# Each one guards a real failure:
#  - signed with Sleight Dev, not ad hoc: an ad hoc release would make every user re-grant
#    Accessibility after each update (the permission is tied to the signature).
#  - hardened runtime: the protections the app is built with (PLAN, Stack).
#  - no get-task-allow: the debugging entitlement must not ship (Base.xcconfig).
#  - arm64 only: 4C-2.
check_binary() {
  local path="$1" name="$2" info
  info="$(codesign -dv --verbose=2 "$path" 2>&1)"
  grep -q "^Authority=$IDENTITY$" <<<"$info" || fail "$name isn't signed with $IDENTITY"
  grep -q "flags=.*(runtime)" <<<"$info"     || fail "$name lacks the hardened runtime"
  if codesign -d --entitlements - "$path" 2>/dev/null | grep -q "get-task-allow"; then
    fail "$name carries the debugging entitlement (get-task-allow)"
  fi
  local exe="$path"
  [ -d "$path" ] && exe="$path/Contents/MacOS/$(defaults read "$PWD/$path/Contents/Info" CFBundleExecutable)"
  [ "$(lipo -archs "$exe")" = "arm64" ] || fail "$name isn't arm64 only ($(lipo -archs "$exe"))"
  ok "$name: $IDENTITY, hardened, arm64, no debug entitlement"
}
check_binary "$APP" "Sleight.app"
check_binary "$APP/Contents/Helpers/SleightGuard" "SleightGuard"
check_binary "$APP/Contents/Helpers/SleightLauncher" "SleightLauncher"
codesign --verify --deep --strict "$APP" || fail "The app's signature doesn't verify"
ok "Signature verifies (deep, strict)"

VERSION="$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)"
DMG="$OUT/Sleight-$VERSION.dmg"

# The dmg holds the app and a shortcut to /Applications, so installing is one drag.
# ditto, not cp, keeps the signature and extended attributes exactly as built.
echo "Making the dmg…"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Sleight.app"
ln -s /Applications "$STAGE/Applications"

# diskutil image, not hdiutil: macOS 26 marks hdiutil's create and attach deprecated. It makes
# an APFS image, which every Mac Sleight supports (macOS 14+) opens.
# Three steps, because diskutil leaves .DS_Store files out when it copies a folder: a writable
# image of the folder, then the layout file copied in, then the compressed read-only dmg (UDZO).
# The mount point is a fresh path inside build/: diskutil creates it and removes it on eject.
RW="$OUT/rw.dmg"
MOUNT="$PWD/$OUT/mount"
diskutil image create from --format UDRW --volumeName "Sleight" "$STAGE" "$RW" >"$OUT/dmg.log" 2>&1 \
  || fail "diskutil couldn't make the writable image. Log: $OUT/dmg.log"
diskutil image attach --nobrowse --mountPoint "$MOUNT" "$RW" >/dev/null \
  || fail "diskutil couldn't open the writable image"
# Finder's layout file for the window (4C-5): Sleight left, Applications right, 128 pt icons.
# Finder finds the icons by name, so the two names above must not change.
# Its saved window position is on the main display; to remake it, see tools/dmg/README.md.
cp tools/dmg/DS_Store "$MOUNT/.DS_Store"
diskutil eject "$MOUNT" >/dev/null
diskutil image create from --format UDZO "$RW" "$DMG" >>"$OUT/dmg.log" 2>&1 \
  || fail "diskutil couldn't make the dmg. Log: $OUT/dmg.log"
rm -rf "$STAGE" "$RW"

# Check what's inside the dmg, not just what went in.
diskutil image attach --nobrowse --readOnly --mountPoint "$MOUNT" "$DMG" >/dev/null \
  || fail "diskutil couldn't open the dmg to check it"
codesign --verify --deep --strict "$MOUNT/Sleight.app" || { diskutil eject "$MOUNT" >/dev/null; fail "The app in the dmg doesn't verify"; }
cmp -s tools/dmg/DS_Store "$MOUNT/.DS_Store" || { diskutil eject "$MOUNT" >/dev/null; fail "The dmg lacks its window layout (.DS_Store)"; }
diskutil eject "$MOUNT" >/dev/null
ok "The app inside the dmg verifies; the window layout is in place"

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "$SHA  $(basename "$DMG")" > "$DMG.sha256"

echo
echo "Sleight $VERSION, commit $(git rev-parse --short HEAD)"
echo "$DMG"
echo "SHA-256 $SHA"
