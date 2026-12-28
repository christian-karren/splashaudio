#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 /path/to/Talkbot.dmg" >&2
    exit 1
fi

output="$1"
root="$(dirname "$0")"
app="${root}/Talkbot.app"
if [[ ! -d "${app}" ]]; then
    echo "Run ./build-app.sh first." >&2
    exit 1
fi

identity="${SPLASHAUDIO_SIGNING_IDENTITY:--}"
notary_args=()
if [[ -n "${NOTARYTOOL_KEYCHAIN_PROFILE:-}" ]]; then
    notary_args=(--keychain-profile "${NOTARYTOOL_KEYCHAIN_PROFILE}")
elif [[ -n "${APP_STORE_CONNECT_API_KEY_PATH:-}${APP_STORE_CONNECT_API_KEY_ID:-}${APP_STORE_CONNECT_API_ISSUER_ID:-}" ]]; then
    : "${APP_STORE_CONNECT_API_KEY_PATH:?Set APP_STORE_CONNECT_API_KEY_PATH for API key notarization}"
    : "${APP_STORE_CONNECT_API_KEY_ID:?Set APP_STORE_CONNECT_API_KEY_ID for API key notarization}"
    : "${APP_STORE_CONNECT_API_ISSUER_ID:?Set APP_STORE_CONNECT_API_ISSUER_ID for API key notarization}"
    notary_args=(--key "${APP_STORE_CONNECT_API_KEY_PATH}" --key-id "${APP_STORE_CONNECT_API_KEY_ID}" --issuer "${APP_STORE_CONNECT_API_ISSUER_ID}")
elif [[ -n "${APPLE_ID:-}${APPLE_TEAM_ID:-}${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    : "${APPLE_ID:?Set APPLE_ID for Apple ID notarization}"
    : "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID for Apple ID notarization}"
    : "${APPLE_APP_SPECIFIC_PASSWORD:?Set APPLE_APP_SPECIFIC_PASSWORD for Apple ID notarization}"
    notary_args=(--apple-id "${APPLE_ID}" --team-id "${APPLE_TEAM_ID}" --password "${APPLE_APP_SPECIFIC_PASSWORD}")
fi
if [[ -n "${notary_args[0]:-}" && "${identity}" == "-" ]]; then
    echo "Set SPLASHAUDIO_SIGNING_IDENTITY to a Developer ID Application identity for notarization." >&2
    exit 1
fi

stage="$(mktemp -d)"
source_folder="${stage}/source"
mount_point="${stage}/volume"
working_image="${stage}/working.dmg"
mounted=false
cleanup() {
    if "${mounted}"; then
        hdiutil detach "${mount_point}" >/dev/null || return
    fi
    rm -rf "${stage}"
}
trap cleanup EXIT
mkdir -p "${source_folder}/.background" "${mount_point}"
ditto "${app}" "${source_folder}/Talkbot.app"
ln -s /Applications "${source_folder}/Applications"
cp "${root}/dmg-background.tiff" "${source_folder}/.background/background.tiff"

hdiutil create -volname "Talkbot" -srcfolder "${source_folder}" -fs HFS+ -format UDRW "${working_image}"
hdiutil attach -nobrowse -noautoopen -mountpoint "${mount_point}" "${working_image}"
mounted=true

osascript - "${mount_point}" <<'APPLESCRIPT'
on run argv
    set mountAlias to POSIX file (item 1 of argv) as alias
    tell application "Finder"
        set targetDisk to item mountAlias
        open targetDisk
        set diskWindow to container window of targetDisk
        tell diskWindow
            set current view to icon view
            set toolbar visible to false
            set sidebar width to 0
            set statusbar visible to false
            set pathbar visible to false
            set bounds to {180, 140, 900, 573}
        end tell
        set viewOptions to icon view options of diskWindow
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 192
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff" of targetDisk
        set position of item "Talkbot.app" of targetDisk to {158, 181}
        set position of item "Applications" of targetDisk to {560, 181}
        close diskWindow
    end tell
end run
APPLESCRIPT

for ((attempt = 0; attempt < 20; attempt++)); do
    [[ -s "${mount_point}/.DS_Store" ]] && break
    sleep 0.5
done
if [[ ! -s "${mount_point}/.DS_Store" ]]; then
    echo "Finder did not save the disk image layout." >&2
    exit 1
fi

hdiutil detach "${mount_point}"
mounted=false
hdiutil convert "${working_image}" -format UDZO -o "${output}"
if [[ "${identity}" == "-" ]]; then
    codesign --force --sign - "${output}"
else
    codesign --force --timestamp --sign "${identity}" "${output}"
    codesign --verify --verbose=2 "${output}"
fi

if [[ -n "${notary_args[0]:-}" ]]; then
    xcrun notarytool submit "${output}" "${notary_args[@]}" --wait
    xcrun stapler staple "${output}"
    xcrun stapler validate "${output}"
fi
