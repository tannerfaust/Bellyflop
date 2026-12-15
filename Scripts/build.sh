#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${CONFIGURATION:-release}"
swift build -c "$configuration" --product Bellyflop
bin="$(swift build -c "$configuration" --show-bin-path)"
app=".build/Bellyflop.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Bellyflop" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/Bellyflop.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE"
if [[ "$configuration" == "release" ]]; then strip -S -x "$app/Contents/MacOS/Bellyflop"; fi
# Sign the helper before the outer bundle.
if [[ "${WITH_WHISPER:-1}" == 1 ]]; then
    Scripts/whisper.sh
    cp .build/whisper/bin/whisper-cli "$app/Contents/MacOS/whisper-cli"
    cp .build/whisper.cpp-1.9.6/LICENSE "$app/Contents/Resources/Whisper-LICENSE"
    codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app/Contents/MacOS/whisper-cli"
else
    rm -f "$app/Contents/MacOS/whisper-cli" "$app/Contents/Resources/Whisper-LICENSE"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --options runtime --entitlements Resources/Bellyflop.entitlements \
  --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --deep "$app"
echo "Built $app"
