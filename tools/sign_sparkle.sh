#!/bin/bash
# Signs the Sparkle.framework inside the app, and the two programs inside it, like the rest of
# Sleight. Runs as the app target's last build phase ("Sign Sparkle"), before Xcode signs the app.
#
# Why: Xcode only signs the framework itself. The programs in it (Autoupdate swaps the app,
# Updater shows its progress) would keep Sparkle's ad hoc signature.
set -euo pipefail

FRAMEWORK="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Sparkle.framework"
IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"   # "-" is ad hoc: builds without the certificate

# Sparkle's XPC services are only for sandboxed apps, which Sleight isn't.
rm -rf "$FRAMEWORK/XPCServices" "$FRAMEWORK/Versions/B/XPCServices"

# Inside out: a bundle's signature covers what's in it. Hardened runtime as for the app.
# No timestamp: Apple's timestamp server is only needed for notarizing.
for item in "Versions/B/Autoupdate" "Versions/B/Updater.app" ""; do
  codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$FRAMEWORK/$item"
done
