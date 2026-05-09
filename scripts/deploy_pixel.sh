#!/usr/bin/env bash
set -euo pipefail

# Source repo .env so build-time secrets (MAPBOX_PUBLIC_TOKEN) reach the
# Flutter build without the caller having to export them manually. The file
# is gitignored, so the token never lands in source control.
ENV_FILE="$(dirname "$0")/../.env"
if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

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

# Mapbox public token for forward-geocoding + static-map thumbnails on the
# caregiver Places screen. Sourced from the host env so the token never lands
# in the repo. Empty token leaves "Add by address" disabled with a clear
# message; "Mark current location" keeps working.
DART_DEFINES=()
if [[ -n "${MAPBOX_PUBLIC_TOKEN:-}" ]]; then
  DART_DEFINES+=("--dart-define=MAPBOX_PUBLIC_TOKEN=${MAPBOX_PUBLIC_TOKEN}")
fi
# LLM backend selection — set ZEKRA_LLM=hf in .env to ship the HF Inference
# build instead of on-device flutter_gemma. HF_TOKEN is the cloud secret;
# baked into the APK, so this build is for our demo phones only.
if [[ -n "${ZEKRA_LLM:-}" ]]; then
  DART_DEFINES+=("--dart-define=ZEKRA_LLM=${ZEKRA_LLM}")
fi
if [[ -n "${HF_TOKEN:-}" ]]; then
  DART_DEFINES+=("--dart-define=HF_TOKEN=${HF_TOKEN}")
fi
if [[ -n "${ZEKRA_HF_MODEL:-}" ]]; then
  DART_DEFINES+=("--dart-define=ZEKRA_HF_MODEL=${ZEKRA_HF_MODEL}")
fi
if [[ -n "${ZEKRA_HF_PROVIDER:-}" ]]; then
  DART_DEFINES+=("--dart-define=ZEKRA_HF_PROVIDER=${ZEKRA_HF_PROVIDER}")
fi

flutter build apk --release "${DART_DEFINES[@]}"

APK=build/app/outputs/flutter-apk/app-release.apk
echo "Installing $APK..."
adb -s "$DEVICE_ID" install -r "$APK"

echo "Launching app..."
adb -s "$DEVICE_ID" shell monkey -p com.zekra.zekra -c android.intent.category.LAUNCHER 1 2>/dev/null || true

echo "Done."
