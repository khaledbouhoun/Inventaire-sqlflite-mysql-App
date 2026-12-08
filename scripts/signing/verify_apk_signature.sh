#!/usr/bin/env bash
# Verifies a release APK and checks that it is signed with the expected
# certificates (same key from one release to the next).
#
# Usage: scripts/signing/verify_apk_signature.sh APP.apk [expected-certificates.txt]
# Exit code 0 only if every check passes.
set -euo pipefail
source "$(dirname "$0")/common.sh"
apksigner=$(find_tool apksigner)

apk="${1:?apk}"
expected="${2:-$(dirname "$0")/../../android/signing/expected-certificates.txt}"
release=$(grep -E '^release_sha256=' "$expected" | cut -d= -f2 | tr -d ' :' | tr 'A-F' 'a-f')
legacy=$(grep -E '^legacy_sha256=' "$expected" | cut -d= -f2 | tr -d ' :' | tr 'A-F' 'a-f' || true)
if [ -z "$release" ] || [ "$release" = "unset" ]; then
  echo "ERROR: release_sha256 is not set in $expected (fill it once the release key exists)." >&2
  exit 1
fi

# Certificates Android uses for a given range of versions.
certs_for() {
  local o
  o=$("$apksigner" verify --verbose --print-certs "$@" "$apk" 2>&1) || { echo "$o" >&2; echo "FAIL: signature invalid ($*)" >&2; exit 1; }
  echo "$o" | grep -E 'certificate SHA-256 digest' | awk '{print $NF}' | tr 'A-F' 'a-f' | sort -u
}

"$apksigner" verify --verbose --print-certs --min-sdk-version 24 "$apk" 2>&1 | grep -vE '^(Picked up|WARNING: META-INF)' || true
fail=0
if [ -z "$legacy" ]; then
  # Plain release: one certificate, the release key, on every Android version.
  for range in "--min-sdk-version 24 --max-sdk-version 27" "--min-sdk-version 28"; do
    # shellcheck disable=SC2086
    certs=$(certs_for $range)
    [ "$certs" = "$release" ] || { echo "FAIL: expected only $release ($range), found: $certs" >&2; fail=1; }
  done
else
  # Key-rotation build: the installed APKs were signed with the legacy key.
  old=$(certs_for --min-sdk-version 24 --max-sdk-version 27)
  new=$(certs_for --min-sdk-version 28)
  [ "$old" = "$legacy" ] || { echo "FAIL: Android 7-8 (API 24-27) would see $old instead of $legacy: they could not update" >&2; fail=1; }
  [ "$new" = "$release" ] || { echo "FAIL: Android 9+ would see $new instead of $release" >&2; fail=1; }
  lineage=$("$apksigner" lineage --in "$apk" --print-certs 2>&1 | grep -E 'SHA-256 digest' | awk '{print $NF}' | tr 'A-F' 'a-f' || true)
  echo "$lineage" | grep -qx "$legacy" && echo "$lineage" | grep -qx "$release" \
    || { echo "FAIL: the APK's rotation lineage does not link $legacy to $release" >&2; fail=1; }
fi
if [ "$fail" -eq 0 ]; then
  echo "OK: $apk is signed with the expected certificate(s)."
else
  exit 1
fi
