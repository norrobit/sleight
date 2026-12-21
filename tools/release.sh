#!/bin/bash
# Builds a Sleight release: the Release app, checked, inside a dmg (docs/decisions.md, 4C-1 … 4C-4),
# and the signed list of versions that tells installed copies about it ("Automatic updates").
#
#   bash tools/release.sh
#
# Output goes to build/release/ (gitignored): Sleight-<version>.dmg, its SHA-256 and appcast.xml.
# Before running it, raise the version and the build number, and add the version to CHANGELOG.md.
# It refuses to make a dmg if any check fails, so a bad build never gets as far as a file to upload.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/release"
DERIVED="$OUT/DerivedData"
APP="$DERIVED/Build/Products/Release/Sleight.app"
IDENTITY="Sleight Dev"   # the certificate in docs/signing.md
REPO="https://github.com/eyeofgrimm/sleight"
SPARKLE_BIN="$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin"   # comes with the package

fail() { echo "✗ $*" >&2; exit 1; }
ok()   { echo "✓ $*"; }

# A release should match a commit, so the source on GitHub is what's in the dmg.
# Only a warning: the script is also run while preparing a release.
if [ -n "$(git status --porcelain)" ]; then
  echo "! Uncommitted changes: this dmg won't match any commit."
fi

# The version people read, and the build number Sparkle compares. Read from the project first, so a
# forgotten number fails now and not after the build.
setting() { sed -n "s/^[[:space:]]*$1 = \(.*\);$/\1/p" | sort -u; }
project="$(cat Sleight.xcodeproj/project.pbxproj)"
VERSION="$(setting MARKETING_VERSION <<<"$project")"
BUILD="$(setting CURRENT_PROJECT_VERSION <<<"$project")"
[ "$(wc -l <<<"$VERSION")" -eq 1 ] || fail "The targets have different versions: $(tr '\n' ' ' <<<"$VERSION")"
[[ "$BUILD" =~ ^[0-9]+$ ]] || fail "The build number isn't one whole number for all targets: $(tr '\n' ' ' <<<"$BUILD")"

# A released version never changes: its dmg is what people have. Rebuilding its own commit is fine.
if tag="$(git rev-parse -q --verify "v$VERSION^{commit}")" && [ "$tag" != "$(git rev-parse HEAD)" ]; then
  fail "$VERSION is already released. Raise MARKETING_VERSION and CURRENT_PROJECT_VERSION."
fi
# If the build number doesn't go up, installed copies see nothing new and never update.
previous="$(git tag --list 'v*' --sort=-v:refname | grep -vx "v$VERSION" | head -1 || true)"
if [ -n "$previous" ]; then
  previous_build="$(git show "$previous:Sleight.xcodeproj/project.pbxproj" | setting CURRENT_PROJECT_VERSION)"
  [ "$BUILD" -gt "$previous_build" ] \
    || fail "The build number ($BUILD) must be higher than in $previous ($previous_build). Raise CURRENT_PROJECT_VERSION."
fi
ok "Version $VERSION, build $BUILD${previous:+ (after $previous)}"

# The update window shows this version's part of CHANGELOG.md. Links to files in the repo are made
# whole, since they'd lead nowhere from there.
NOTES="$(awk -v v="[$VERSION]" '/^## /{on = ($2 == v); next} /^\[[^]]*\]: /{next} on' CHANGELOG.md \
  | sed -E "s#\]\(([A-Za-z_./-]+\.md)#](${REPO}/blob/v${VERSION}/\1#g")"
grep -q '[^[:space:]]' <<<"$NOTES" || fail "CHANGELOG.md has nothing under [$VERSION]"
if grep -qF ']]>' <<<"$NOTES"; then fail "CHANGELOG.md's text for $VERSION contains ]]>, which would break appcast.xml"; fi
ok "Release notes found in CHANGELOG.md"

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

# The checks, for the app, both helpers it carries in Contents/Helpers, and Sparkle.
# Each one guards a real failure:
#  - signed with Sleight Dev, not ad hoc: an ad hoc release would make every user re-grant
#    Accessibility after each update (the permission is tied to the signature).
#  - hardened runtime: the protections the app is built with (PLAN, Stack).
#  - no get-task-allow: the debugging entitlement must not ship (Base.xcconfig).
#  - arm64 only: 4C-2. Not for Sparkle, which comes ready-made for both kinds of Mac.
check_signature() {
  local path="$1" name="$2" info
  info="$(codesign -dv --verbose=2 "$path" 2>&1)"
  grep -q "^Authority=$IDENTITY$" <<<"$info" || fail "$name isn't signed with $IDENTITY"
  grep -q "flags=.*(runtime)" <<<"$info"     || fail "$name lacks the hardened runtime"
  if codesign -d --entitlements - "$path" 2>/dev/null | grep -q "get-task-allow"; then
    fail "$name carries the debugging entitlement (get-task-allow)"
  fi
}
check_binary() {
  local path="$1" name="$2"
  check_signature "$path" "$name"
  local exe="$path"
  [ -d "$path" ] && exe="$path/Contents/MacOS/$(defaults read "$PWD/$path/Contents/Info" CFBundleExecutable)"
  [ "$(lipo -archs "$exe")" = "arm64" ] || fail "$name isn't arm64 only ($(lipo -archs "$exe"))"
  ok "$name: $IDENTITY, hardened, arm64, no debug entitlement"
}
check_binary "$APP" "Sleight.app"
check_binary "$APP/Contents/Helpers/SleightGuard" "SleightGuard"
check_binary "$APP/Contents/Helpers/SleightLauncher" "SleightLauncher"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for part in "" "/Versions/B/Autoupdate" "/Versions/B/Updater.app"; do   # tools/sign_sparkle.sh
  check_signature "$SPARKLE$part" "Sparkle.framework$part"
done
[ ! -e "$SPARKLE/Versions/B/XPCServices" ] || fail "Sparkle's XPC services are still in the app"
ok "Sparkle and its helpers: $IDENTITY, hardened, no debug entitlement"
codesign --verify --deep --strict "$APP" || fail "The app's signature doesn't verify"
ok "Signature verifies (deep, strict)"

# What the built app will really use: its version, where it looks for updates, and the key it trusts.
# A copy released with a wrong key or address can never be reached by an update again.
info() { defaults read "$PWD/$APP/Contents/Info" "$1" 2>/dev/null || true; }
[ "$(info CFBundleShortVersionString) $(info CFBundleVersion)" = "$VERSION $BUILD" ] \
  || fail "The built app says $(info CFBundleShortVersionString) ($(info CFBundleVersion)), not $VERSION ($BUILD)"
[ "$(info SUFeedURL)" = "$REPO/releases/latest/download/appcast.xml" ] \
  || fail "The app looks for updates at the wrong address: $(info SUFeedURL)"
[ -n "$(info SUPublicEDKey)" ] || fail "No update key: SLEIGHT_UPDATE_KEY in xcconfig/Base.xcconfig is empty (docs/signing.md)"
my_key="$("$SPARKLE_BIN/generate_keys" -p)" || fail "No update key in the keychain (docs/signing.md)"
[ "$(info SUPublicEDKey)" = "$my_key" ] || fail "SLEIGHT_UPDATE_KEY isn't the public half of the update key in the keychain"
ok "The app trusts the update key in the keychain"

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

# The list of versions installed copies read. It only ever holds the newest one: Sparkle needs no
# other. The dmg is signed, and so is the list itself; an app refuses either if it was changed.
echo "Writing appcast.xml…"
FEED="$OUT/appcast.xml"
dmg_signature="$("$SPARKLE_BIN/sign_update" "$DMG")" || fail "Couldn't sign the dmg with the update key"
cat > "$FEED" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Sleight</title>
    <sparkle:bundleIdentifier>$(info CFBundleIdentifier)</sparkle:bundleIdentifier>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(info LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[
$NOTES
]]></description>
      <enclosure url="$REPO/releases/download/v$VERSION/$(basename "$DMG")" type="application/octet-stream" $dmg_signature/>
    </item>
  </channel>
</rss>
XML
"$SPARKLE_BIN/sign_update" "$FEED" >/dev/null || fail "Couldn't sign appcast.xml with the update key"
xmllint --noout "$FEED" || fail "appcast.xml isn't valid XML"
"$SPARKLE_BIN/sign_update" --verify "$FEED" >/dev/null || fail "appcast.xml's signature doesn't verify"
ok "appcast.xml signed"

echo
echo "Sleight $VERSION, commit $(git rev-parse --short HEAD)"
echo "$DMG"
echo "SHA-256 $SHA"
echo "$FEED"
echo
echo "Attach both files to the GitHub release v$VERSION, and publish it as the latest release:"
echo "installed copies only look at the latest one."
