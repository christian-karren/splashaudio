#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 /path/to/SplashAudio.dmg" >&2
    exit 1
fi

output="$1"
root="$(dirname "$0")"
app="${root}/Splash Audio.app"
if [[ ! -d "${app}" ]]; then
    echo "Run ./build-app.sh first." >&2
    exit 1
fi

stage="$(mktemp -d)"
trap 'rm -rf "${stage}"' EXIT
ditto "${app}" "${stage}/Splash Audio.app"
ln -s /Applications "${stage}/Applications"

hdiutil create -volname "Splash Audio" -srcfolder "${stage}" -fs HFS+ -format UDZO "${output}"
codesign --sign - "${output}"
