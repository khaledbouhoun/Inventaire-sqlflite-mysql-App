#!/usr/bin/env bash
# Re-signs a release APK so that it installs as an update over APKs signed
# with the OLD key:
#   * v1/v2 signatures with the OLD key   -> Android 7.0-8.1 (API 24-27)
#   * v3 signature with the NEW key + lineage -> Android 9+ (API 28+)
#
# Usage: OLD_KS_PASS=... NEW_KS_PASS=... \
#   scripts/signing/sign_with_rotation.sh IN.apk OUT.apk OLD.keystore OLD_ALIAS NEW.jks NEW_ALIAS lineage.bin
set -euo pipefail
source "$(dirname "$0")/common.sh"
apksigner=$(find_tool apksigner)
zipalign=$(find_tool zipalign)

in="$1"; out="$2"; old_ks="$3"; old_alias="$4"; new_ks="$5"; new_alias="$6"; lineage="$7"
: "${OLD_KS_PASS:?set OLD_KS_PASS}"; : "${NEW_KS_PASS:?set NEW_KS_PASS}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$zipalign" -f -p 4 "$in" "$tmp/aligned.apk"
"$apksigner" sign --out "$out" \
  --ks "$old_ks" --ks-key-alias "$old_alias" --ks-pass env:OLD_KS_PASS --key-pass env:"${OLD_KEY_PASS_VAR:-OLD_KS_PASS}" \
  --next-signer --ks "$new_ks" --ks-key-alias "$new_alias" --ks-pass env:NEW_KS_PASS --key-pass env:"${NEW_KEY_PASS_VAR:-NEW_KS_PASS}" \
  --lineage "$lineage" --rotation-min-sdk-version 28 \
  "$tmp/aligned.apk"
"$apksigner" verify --verbose --print-certs "$out"
echo "Signed: $out"
