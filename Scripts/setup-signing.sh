#!/bin/bash
# Creates the self-signed "Spk Local Code Signing" certificate and imports it
# into the login keychain. Idempotent: does nothing if the identity exists.
#
# Why: macOS TCC (microphone/accessibility/...) ties permissions to the code
# signing identity. Ad-hoc signing changes identity on every rebuild, wiping
# all grants; a stable self-signed certificate keeps them forever.
set -euo pipefail

IDENTITY="Spk Local Code Signing"

if security find-identity | grep -q "$IDENTITY"; then
    echo "Signing identity '$IDENTITY' already exists, skipping."
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP/spk_cs.key" -out "$TMP/spk_cs.crt" -days 3650 \
    -subj "/CN=$IDENTITY" \
    -addext "extendedKeyUsage=codeSigning" \
    -addext "keyUsage=critical,digitalSignature" 2>/dev/null

openssl pkcs12 -export -out "$TMP/spk_cs.p12" \
    -inkey "$TMP/spk_cs.key" -in "$TMP/spk_cs.crt" -passout pass:spklocal

security import "$TMP/spk_cs.p12" -k ~/Library/Keychains/login.keychain-db \
    -P spklocal -T /usr/bin/codesign

echo "Created signing identity '$IDENTITY' (valid 10 years)."
echo "Note: on first sign, Keychain may ask to allow codesign access — click 'Always Allow'."
