#!/usr/bin/env bash
# Builds the Android APK connected to the Oratge backend (token from Dopbase).
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH=$HOME/development/flutter/bin:$PATH ANDROID_HOME=$HOME/Android/Sdk JAVA_HOME=$HOME/development/jdk21
API=${ORATGE_API:-http://100.96.0.121:8199}
TOKEN=$(secret-get oratge/ORATGE_API_TOKEN)
VERSION=$(awk -F': ' '/^version:/ {print $2; exit}' pubspec.yaml | tr -d '[:space:]')
VERSION_NAME="${VERSION%%+*}"
VERSION_CODE="${VERSION##*+}"
flutter build apk --release --split-per-abi \
  --dart-define=ORATGE_API="$API" \
  --dart-define=ORATGE_TOKEN="$TOKEN" \
  --dart-define=ORATGE_VERSION="$VERSION_NAME" \
  --dart-define=ORATGE_BUILD="$VERSION_CODE"
ls -la build/app/outputs/flutter-apk/
