#!/usr/bin/env bash
# Builds the release APK with the API configuration from env.json.
# Usage: scripts/build_release.sh [extra flutter build args]
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f env.json ]; then
  echo "ERROR: env.json not found. Copy env.example.json to env.json and set API_KEY." >&2
  exit 1
fi

key=$(python3 -c 'import json,sys; print(json.load(open("env.json")).get("API_KEY","").strip())' 2>/dev/null || true)
if [ -z "$key" ] || [ "$key" = "your-api-key-here" ]; then
  echo "ERROR: API_KEY is empty in env.json (it must match APP_API_KEY on the Laravel server)." >&2
  exit 1
fi

flutter pub get
flutter test
flutter build apk --release --dart-define-from-file=env.json "$@"
echo "APK: build/app/outputs/flutter-apk/app-release.apk"
echo "Next (docs/RELEASE_SIGNING.md): while phones still run 1.0.0, re-sign with"
echo "  scripts/signing/sign_with_rotation.sh, then always check with"
echo "  scripts/signing/verify_apk_signature.sh <apk>"
