#!/usr/bin/env bash
# Proves that the new release key succeeds the key that signed the APKs
# already installed (the debug key of the PC that built them), so that
# Android 9+ accepts the new APK as an UPDATE (no uninstall, no data loss).
#
# Usage: OLD_KS_PASS=... NEW_KS_PASS=... \
#   scripts/signing/create_rotation_lineage.sh OLD.keystore OLD_ALIAS NEW.jks NEW_ALIAS OUT-lineage.bin
# Debug keystores: alias androiddebugkey, password "android".
set -euo pipefail
source "$(dirname "$0")/common.sh"
apksigner=$(find_tool apksigner)

old_ks="$1"; old_alias="$2"; new_ks="$3"; new_alias="$4"; out="$5"
refuse_inside_repo "$out"
: "${OLD_KS_PASS:?set OLD_KS_PASS}"; : "${NEW_KS_PASS:?set NEW_KS_PASS}"
"$apksigner" rotate --out "$out" \
  --old-signer --ks "$old_ks" --ks-key-alias "$old_alias" --ks-pass env:OLD_KS_PASS --key-pass env:"${OLD_KEY_PASS_VAR:-OLD_KS_PASS}" \
  --new-signer --ks "$new_ks" --ks-key-alias "$new_alias" --ks-pass env:NEW_KS_PASS --key-pass env:"${NEW_KEY_PASS_VAR:-NEW_KS_PASS}"
"$apksigner" lineage --in "$out" --print-certs
echo "Lineage written to $out — back it up with the keystores."
