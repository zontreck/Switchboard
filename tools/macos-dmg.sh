#!/usr/bin/env bash
# Makes the disk image, Switchboard.dmg, with the app in
# build/macos/Build/Products/Release, and signs it.
#
#   flutter build macos
#   tools/macos-sign.sh build/macos/Build/Products/Release/Switchboard.app macos/Runner/Release.entitlements
#   tools/macos-dmg.sh
#
# The app in it is taken as it is, so sign (and notarize) it first.
# Needs appdmg (npm install -g appdmg).
#
# Settings (environment variables), the same as those of tools/macos-sign.sh:
#   MACOS_SIGN_IDENTITY, MACOS_NOTARIZE, MACOS_SIGNING, MACOS_KEYCHAIN_PASSWORD
set -euo pipefail
cd "$(dirname "$0")/.."

identity_name="${MACOS_SIGN_IDENTITY:-Developer ID Application}"
image=Switchboard.dmg

# appdmg doesn't replace an old one.
rm -f "$image"
appdmg installers/macos/config.json "$image"

if [ -n "${MACOS_KEYCHAIN_PASSWORD:-}" ]; then
  security unlock-keychain -p "$MACOS_KEYCHAIN_PASSWORD" "$HOME/Library/Keychains/login.keychain-db"
fi
identity="$(security find-identity -v -p codesigning | grep -F "$identity_name" | awk 'NR == 1 {print $2}' || true)"
if [ -z "$identity" ]; then
  problem="No code signing certificate matching \"$identity_name\" in the keychain, so $image is not signed."
  if [ "${MACOS_SIGNING:-optional}" = required ]; then echo "ERROR: $problem" >&2; exit 1; fi
  echo "WARNING: $problem" >&2
  exit 0
fi
codesign --force --timestamp --sign "$identity" "$image"
codesign --verify --strict "$image"

if [ "${MACOS_NOTARIZE:-false}" = true ]; then
  tools/macos-notarize.sh "$image"
else
  echo "Signed (not notarized): $image"
fi
