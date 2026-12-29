#!/usr/bin/env bash
# Build Talkbot.app from the Swift package.

set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="splashaudio"
BUNDLE="Talkbot.app"
BUILD_CFG="release"
MODEL_CACHE=".build/bundled-models"

echo "==> Preparing bundled speech models…"
bash fetch-models.sh "${MODEL_CACHE}"

echo "==> Compiling (${BUILD_CFG}, arm64)…"
swift build -c "${BUILD_CFG}" --arch arm64
BIN_DIR="$(swift build -c "${BUILD_CFG}" --arch arm64 --show-bin-path)"

echo "==> Assembling ${BUNDLE}…"
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS"
mkdir -p "${BUNDLE}/Contents/Resources"

cp "${BIN_DIR}/${APP_NAME}" "${BUNDLE}/Contents/MacOS/${APP_NAME}"
cp Info.plist "${BUNDLE}/Contents/Info.plist"
cp AppIcon.icns "${BUNDLE}/Contents/Resources/"
cp .build/checkouts/FluidAudio/LICENSE "${BUNDLE}/Contents/Resources/FluidAudio-LICENSE.txt"
cp ModelNotices.txt "${BUNDLE}/Contents/Resources/"
cp -R "${MODEL_CACHE}" "${BUNDLE}/Contents/Resources/Models"

# Bundle any package resources that landed next to the binary.
shopt -s nullglob
for resource in "${BIN_DIR}"/*.bundle; do
    cp -R "${resource}" "${BUNDLE}/Contents/Resources/"
done
shopt -u nullglob

identity="${SPLASHAUDIO_SIGNING_IDENTITY:--}"
if [[ "${identity}" == "-" ]]; then
    echo "==> Ad-hoc codesigning (local development)…"
    codesign --force --sign - --entitlements Talkbot.entitlements "${BUNDLE}"
else
    if [[ "${identity}" != "Developer ID Application: "?* && ! "${identity}" =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "SPLASHAUDIO_SIGNING_IDENTITY must be a Developer ID Application identity name or its SHA-1 fingerprint." >&2
        exit 1
    fi
    echo "==> Codesigning with Developer ID…"
    codesign --force --options runtime --timestamp --entitlements Talkbot.entitlements --sign "${identity}" "${BUNDLE}"
    codesign --verify --deep --strict --verbose=2 "${BUNDLE}"
fi

echo ""
echo "Built: $(pwd)/${BUNDLE}"
echo ""
echo "Next steps:"
echo "  1. mv \"${BUNDLE}\" /Applications/"
echo "  2. Open \"/Applications/${BUNDLE}\" and grant any missing permissions."
echo "  3. Tap either Option key by itself in another app to dictate."
