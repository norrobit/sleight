# Signing — Sleight

Why: macOS ties the Accessibility permission to the app's signature. Sleight is signed with one fixed self-signed certificate, **Sleight Dev**, for dev builds and releases, so the permission survives rebuilds and updates. Decision and trade-offs: docs/decisions.md, "Phase 1 · Decisions before building".

Builds without the certificate (anyone building from source) fall back to ad-hoc signing and still work. They just need Accessibility re-granted after a rebuild.

## The certificate

Created 2026-12-14 on Grimm's Mac. SHA-1 fingerprint starts `2A9B3ECB`, valid until 14 Dec 2036.

**It holds the name only.** Everything in a certificate is embedded in every app it signs, and anyone can read it out of a release (`codesign -d --extract-certificates`). So the subject is `CN=Sleight Dev` and nothing else: no email, organisation or location.

**Why it was made with `openssl`, not Keychain Access:** Keychain Access's Certificate Assistant autofills the email address and keeps a country field even when it's cleared. A certificate made with `openssl` has exactly the fields we give it.

How it was made (for the record; don't repeat it unless the certificate is replaced, because a new certificate means every user re-grants Accessibility once):

```bash
# sleight-dev.cnf
[ req ]
distinguished_name = dn
prompt             = no
x509_extensions    = codesign
[ dn ]
CN = Sleight Dev
[ codesign ]
basicConstraints     = critical, CA:false
keyUsage             = critical, digitalSignature
extendedKeyUsage     = critical, codeSigning
subjectKeyIdentifier = hash
```

```bash
openssl req -x509 -newkey rsa:2048 -nodes -days 3653 -config sleight-dev.cnf -keyout key.pem -out cert.pem
openssl pkey -in key.pem -traditional -out key-rsa.pem   # format `security import` reads
security import key-rsa.pem -k ~/Library/Keychains/login.keychain-db -t priv -f openssl -T /usr/bin/codesign
security import cert.pem    -k ~/Library/Keychains/login.keychain-db -t cert -f x509
rm key.pem key-rsa.pem cert.pem   # the key now lives only in the keychain
```

`-T /usr/bin/codesign` puts `codesign` on the key's access list. macOS still asked for the keychain password on a build (2026-12-15). Answer it with your password and **Always Allow** (plain Allow only covers that one use). If it keeps asking, run this yourself; it prompts for the login keychain password and lets Apple's signing tools use the key:

```bash
security set-key-partition-list -S apple-tool:,apple: -s -D "key-rsa" ~/Library/Keychains/login.keychain-db
```

### After creating (Grimm, in Keychain Access)

1. **Trust it for code signing:** login keychain → **My Certificates** → double-click `Sleight Dev` → **Trust** → **Code Signing: Always Trust**. Close the window, enter your password.
2. **Back it up:** right-click `Sleight Dev` → **Export "Sleight Dev"…** → `.p12` with a password. Keep the file and its password somewhere safe (e.g. the password manager). If the private key is lost, everyone has to re-grant Accessibility once.
3. **On another Mac:** import that `.p12` (double-click it), then do step 1 there. Never create a new certificate for a new Mac.

Check what the certificate holds (prints field names, hides values):

```bash
security find-certificate -c "Sleight Dev" -p | openssl x509 -noout -subject -nameopt multiline | sed -E 's/= .*/= <hidden>/'
```

Expect a single line under `subject=`: `commonName`.

## Use it for builds

```bash
cp xcconfig/Local.xcconfig.example xcconfig/Local.xcconfig
```

`Local.xcconfig` is gitignored. If macOS asks whether `codesign` may use the key, enter your password and choose **Always Allow** (see above).

Check a build:

```bash
codesign -dv --verbose=2 "$(xcodebuild -scheme Sleight -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $2}')/Sleight.app"
```

Expect `Authority=Sleight Dev` and the `runtime` flag (hardened runtime). Ad-hoc builds show `Signature=adhoc` and no `runtime` flag: Xcode leaves hardened runtime out when signing ad-hoc.

## The update key

Sleight only installs an update signed with this key (docs/decisions.md, "Automatic updates"). It's separate from the certificate and matters more: **whoever has it can put any program on every Mac that runs Sleight.** If it's lost, no installed copy can be updated again; everyone has to download the next version by hand.

The private half lives in Grimm's login keychain, the public half in `xcconfig/Base.xcconfig` (`SLEIGHT_UPDATE_KEY`), which is safe to publish. With `SLEIGHT_UPDATE_KEY` empty, updates show as unavailable and `tools/release.sh` refuses to make a release.

Sparkle's tools come with the package, in `SourcePackages/artifacts/sparkle/Sparkle/bin` inside the build folder.

1. **Make it, once:** `generate_keys`. It saves the private half in the keychain and prints the public half. Run again, it shows the same key and changes nothing.
2. **Back it up:** `generate_keys -x sleight-update-key.txt` writes the private half to a file. Put its contents in the password manager, next to the certificate's `.p12`, and delete the file. Never commit it.
3. **On another Mac:** `generate_keys -f sleight-update-key.txt`, then delete the file.

If macOS asks whether `generate_keys` or `sign_update` may use the key, enter your password and choose **Always Allow**.

One key can sign the updates of several apps. Sleight refuses a list of versions that doesn't name Sleight (`SURequireFeedBundleIdentifier`), so another app's list can't be passed off as its own.

## Releases (Phase 4)

Signed with the same certificate, not notarized. The README explains the Gatekeeper first-launch step (System Settings → Privacy & Security → Open Anyway) and why.

1. Raise `MARKETING_VERSION` (what people read) and `CURRENT_PROJECT_VERSION` (what Sparkle compares) for every target, and give the version its own section in `CHANGELOG.md`. That section is what people see in the update window.
2. Commit, then `bash tools/release.sh`. It checks everything above and writes the dmg and `appcast.xml`, the signed list of versions.
3. Make a GitHub release tagged `v<version>` with **both files** attached, not as a draft or pre-release. Installed copies read `appcast.xml` from whichever release is the latest, so a release without it breaks checking until it's added.
