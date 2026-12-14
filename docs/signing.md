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

## Releases (Phase 4)

Signed with the same certificate, not notarized. The README explains the Gatekeeper first-launch step (System Settings → Privacy & Security → Open Anyway) and why.
