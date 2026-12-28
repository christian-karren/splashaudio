#!/usr/bin/env bash
# Build Talkbot.app from the Swift package.

set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="splashaudio"
BUNDLE="Talkbot.app"
BUILD_CFG="release"
BIN_PATH=".build/universal/${APP_NAME}"
MODEL_CACHE=".build/bundled-models"

echo "==> Preparing bundled speech models…"
bash fetch-models.sh "${MODEL_CACHE}"

echo "==> Compiling (${BUILD_CFG}, universal)…"
# One architecture at a time: a combined build fails to link FluidAudio's binary dependency.
slices=()
for arch in arm64 x86_64; do
    swift build -c "${BUILD_CFG}" --arch "${arch}"
    BIN_DIR="$(swift build -c "${BUILD_CFG}" --arch "${arch}" --show-bin-path)"
    slices+=("${BIN_DIR}/${APP_NAME}")
done

mkdir -p "$(dirname "${BIN_PATH}")"
lipo -create "${slices[@]}" -output "${BIN_PATH}"
lipo "${BIN_PATH}" -verify_arch arm64 x86_64

echo "==> Assembling ${BUNDLE}…"
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS"
mkdir -p "${BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${BUNDLE}/Contents/MacOS/${APP_NAME}"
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
    codesign --force --sign - "${BUNDLE}"
else
    if [[ ! "${identity}" =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "SPLASHAUDIO_SIGNING_IDENTITY must be the signing certificate’s SHA-1 fingerprint." >&2
        exit 1
    fi
    identifier=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' Info.plist)
    echo "==> Codesigning with the private release identity…"
    codesign --force --timestamp=none --sign "${identity}" \
        --requirements "=designated => identifier \"${identifier}\" and certificate leaf = H\"${identity}\"" "${BUNDLE}"
fi

echo ""
echo "Built: $(pwd)/${BUNDLE}"
echo ""
echo "Next steps:"
echo "  1. mv \"${BUNDLE}\" /Applications/"
echo "  2. Open \"/Applications/${BUNDLE}\" and grant any missing permissions."
echo "     If macOS blocks this build, check Privacy & Security for Open Anyway."
echo "     If macOS doesn't offer Open Anyway, stop and contact the build provider."
echo "  3. Tap either Option key by itself in another app to dictate."
