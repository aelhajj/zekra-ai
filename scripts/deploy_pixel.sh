#!/usr/bin/env bash
set -euo pipefail

# Find a connected Pixel device via adb
DEVICE_ID=$(adb devices | awk 'NR>1 && $2=="device" {print $1}' | while read -r id; do
  model=$(adb -s "$id" shell getprop ro.product.model 2>/dev/null)
  if echo "$model" | grep -qi "pixel"; then
    echo "$id"
    break
  fi
done)

if [[ -z "$DEVICE_ID" ]]; then
  echo "Error: no Pixel device found. Check 'adb devices'." >&2
  exit 1
fi

MODEL=$(adb -s "$DEVICE_ID" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
echo "Found: $MODEL ($DEVICE_ID)"

echo "Building release APK..."
cd "$(dirname "$0")/../flutter"
flutter build apk --release

APK=build/app/outputs/flutter-apk/app-release.apk
echo "Installing $APK..."
adb -s "$DEVICE_ID" install -r "$APK"

echo "Launching app..."
adb -s "$DEVICE_ID" shell monkey -p com.zekra.zekra -c android.intent.category.LAUNCHER 1 2>/dev/null || true

echo "Done."
