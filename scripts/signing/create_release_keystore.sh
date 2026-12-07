#!/usr/bin/env bash
# Creates the PERMANENT release keystore, once, OUTSIDE the repository.
# Usage: scripts/signing/create_release_keystore.sh /secure/dir/inventaire-release.jks [alias]
# Passwords are asked interactively by keytool (never put them in the command line).
# Then: back it up (docs/RELEASE_SIGNING.md) and record its SHA-256 in
# android/signing/expected-certificates.txt.
set -euo pipefail
source "$(dirname "$0")/common.sh"

ks="${1:?path of the new keystore (outside the repository)}"
alias="${2:-inventaire-release}"
refuse_inside_repo "$ks"
if [ -e "$ks" ]; then
  echo "ERROR: $ks already exists. Never replace the release key: installed apps could no longer be updated." >&2
  exit 1
fi
keytool -genkeypair -v -keystore "$ks" -storetype PKCS12 -alias "$alias" \
  -keyalg RSA -keysize 4096 -validity 10950 \
  -dname "CN=Inventaire, O=Zakawatt, C=DZ"
echo
echo "Certificate fingerprint (put it in android/signing/expected-certificates.txt as release_sha256):"
keytool -list -v -keystore "$ks" -alias "$alias" | grep -E 'SHA256:' || true
