#!/usr/bin/env bash
# Builds the Android APK and publishes it to the Oratge backend.
set -euo pipefail
cd "$(dirname "$0")/.."
API=${ORATGE_API:-http://100.96.0.121:8199}
NOTES=${1:-}

./tool/build_apk.sh

TOKEN=$(secret-get oratge/ORATGE_API_TOKEN)
VERSION=$(awk -F': ' '/^version:/ {print $2; exit}' pubspec.yaml | tr -d '[:space:]')
VERSION_NAME="${VERSION%%+*}"
VERSION_CODE="${VERSION##*+}"
APK=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
[[ -f "$APK" ]] || { echo "Missing APK: $APK" >&2; exit 1; }

ENC_NOTES=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$NOTES")
curl --fail-with-body -sS \
  -H "Authorization: Bearer $TOKEN" \
  --upload-file "$APK" \
  "$API/v1/app/publish?platform=android&versionName=$VERSION_NAME&versionCode=$VERSION_CODE&notes=$ENC_NOTES"
echo
curl -fsS "$API/app/latest?platform=android"
echo
