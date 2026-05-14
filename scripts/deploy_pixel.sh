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
# LLM backend selection.
#
# Default for demo builds: HF Inference (`ZEKRA_LLM=hf`) with
# `google/gemma-4-26B-A4B-it` via `featherless-ai`. The on-device
# flutter_gemma path is currently broken on Android with the 0.15 upgrade
# (ModelType.gemma4 + .litertlm produces empty system instruction + no
# tools — the model identifies as "a large language model" and never
# fires a tool). Until that's fixed upstream, HF is the only working
# backend for the Pixel APK.
#
# To explicitly force on-device (for engine-init debugging, etc.), pass
# `ZEKRA_LLM=local` in the env. Anything else (or empty + HF_TOKEN
# present) routes through HF.
if [[ -z "${ZEKRA_LLM:-}" && -n "${HF_TOKEN:-}" ]]; then
  ZEKRA_LLM=hf
fi
if [[ -n "${ZEKRA_LLM:-}" ]]; then
  DART_DEFINES+=("--dart-define=ZEKRA_LLM=${ZEKRA_LLM}")
fi
if [[ -n "${HF_TOKEN:-}" ]]; then
  DART_DEFINES+=("--dart-define=HF_TOKEN=${HF_TOKEN}")
fi
# featherless-ai measured ~0.7s/call vs novita 5.3s vs auto 9.4s
# (2026-05-13, single-call probe on google/gemma-4-26B-A4B-it). deepinfra
# was removed from HF's unified provider list 2026-05-10 — do not default
# to it. Sweep providers again before changing the default — see
# `reference_hf_inference_providers_gemma4` memory.
: "${ZEKRA_HF_MODEL:=google/gemma-4-26B-A4B-it}"
: "${ZEKRA_HF_PROVIDER:=featherless-ai}"
DART_DEFINES+=("--dart-define=ZEKRA_HF_MODEL=${ZEKRA_HF_MODEL}")
DART_DEFINES+=("--dart-define=ZEKRA_HF_PROVIDER=${ZEKRA_HF_PROVIDER}")

if [[ "${ZEKRA_LLM:-local}" == "hf" ]]; then
  echo "[deploy] LLM backend: HF Inference (${ZEKRA_HF_MODEL} via ${ZEKRA_HF_PROVIDER})"
else
  echo "[deploy] LLM backend: on-device flutter_gemma (currently broken with 0.15 — see deploy_pixel.sh comment)"
fi

flutter build apk --release "${DART_DEFINES[@]}"

APK=build/app/outputs/flutter-apk/app-release.apk
echo "Installing $APK..."
adb -s "$DEVICE_ID" install -r "$APK"

echo "Launching app..."
adb -s "$DEVICE_ID" shell monkey -p com.zekra.zekra -c android.intent.category.LAUNCHER 1 2>/dev/null || true

echo "Done."
