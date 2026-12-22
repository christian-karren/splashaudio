#!/usr/bin/env bash
# Build Splash Audio.app from the Swift package.

set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="splashaudio"
BUNDLE="Splash Audio.app"
BUILD_CFG="release"
ARCHS=(--arch arm64 --arch x86_64)

echo "==> Compiling (${BUILD_CFG}, universal)…"
swift build -c "${BUILD_CFG}" "${ARCHS[@]}"

BIN_PATH="$(swift build -c "${BUILD_CFG}" "${ARCHS[@]}" --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Build failed: binary missing at ${BIN_PATH}" >&2
    exit 1
fi
lipo "${BIN_PATH}" -verify_arch arm64 x86_64

echo "==> Assembling ${BUNDLE}…"
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS"
mkdir -p "${BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${BUNDLE}/Contents/MacOS/${APP_NAME}"
cp Info.plist "${BUNDLE}/Contents/Info.plist"
cp AppIcon.icns "${BUNDLE}/Contents/Resources/"

# Bundle any WhisperKit Core ML resources that landed next to the binary.
BIN_DIR="$(dirname "${BIN_PATH}")"
shopt -s nullglob
for resource in "${BIN_DIR}"/*.bundle; do
    cp -R "${resource}" "${BUNDLE}/Contents/Resources/"
done
shopt -u nullglob

echo "==> Ad-hoc codesigning…"
codesign --force --deep --sign - "${BUNDLE}"

echo ""
echo "Built: $(pwd)/${BUNDLE}"
echo ""
echo "Next steps:"
echo "  1. mv \"${BUNDLE}\" /Applications/"
echo "  2. Open \"/Applications/${BUNDLE}\" and follow the setup window."
echo "     If macOS blocks this build, check Privacy & Security for Open Anyway."
echo "     If macOS doesn't offer Open Anyway, stop and contact the build provider."
echo "  3. System Settings → Privacy & Security → Accessibility → add Splash Audio."
echo "  4. Allow Microphone access from the setup window when prompted."
echo "  5. Press ⌘⇧; anywhere to dictate."
