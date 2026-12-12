#!/bin/bash
# CI only: imports the release signing certificate into a temporary keychain and trusts it for
# code signing, so make-app.sh signs with it.
#
# Releases are signed with one self-signed certificate that never changes (from the
# MACOS_SIGNING_P12 secret, base64, and MACOS_SIGNING_PASSWORD). macOS ties privacy permissions
# (Full Disk Access, folder access) to the signature, so with the same certificate every update
# keeps them. Without it each build would be a new app to macOS and ask again.
set -euo pipefail

: "${MACOS_SIGNING_P12:?}" "${MACOS_SIGNING_PASSWORD:?}" "${RUNNER_TEMP:?}"
NAME="MacFreeUp Release Signing"
KC="$RUNNER_TEMP/signing.keychain-db"
KC_PASSWORD="$(openssl rand -hex 16)"

security create-keychain -p "$KC_PASSWORD" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KC_PASSWORD" "$KC"
printf '%s' "$MACOS_SIGNING_P12" | base64 --decode > "$RUNNER_TEMP/signing.p12"
security import "$RUNNER_TEMP/signing.p12" -k "$KC" -P "$MACOS_SIGNING_PASSWORD" -T /usr/bin/codesign >/dev/null
rm -f "$RUNNER_TEMP/signing.p12"
security set-key-partition-list -S apple-tool:,apple: -s -k "$KC_PASSWORD" "$KC" >/dev/null
# Searched by codesign, next to the runner's own keychains.
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')

security find-certificate -c "$NAME" -p "$KC" > "$RUNNER_TEMP/signing.pem"
sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$RUNNER_TEMP/signing.pem"
security find-identity -v -p codesigning "$KC"
echo "MACFREEUP_SIGN_IDENTITY=$NAME" >> "${GITHUB_ENV:-/dev/null}"
