#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "${BELLYFLOP_WEB_TEST:-}" == 1 ]] || { echo "Requires BELLYFLOP_WEB_TEST=1"; exit 2; }
# SwiftPM's testable executable includes the real app model and command panel.
swift build --build-tests -j 2
d=$(swift build --show-bin-path)
app=.build/web/WebCheck.app
mkdir -p "$app/Contents/MacOS"
swiftc -parse-as-library -package-name Bellyflop -swift-version 6 -I "$d" Scripts/Web/Check.swift "$d"/ExecutableModules/*testable.o "$d"/{Desktop,Flight,Providers,Voice}.o -o "$app/Contents/MacOS/WebCheck"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WebCheck</string><key>CFBundleName</key><string>WebCheck</string><key>CFBundleIdentifier</key><string>org.bellyflop.WebCheck</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string></dict></plist>
PLIST
codesign --force --sign - "$app"
pad=.build/web/WebPad.app
mkdir -p "$pad/Contents/MacOS"
cp "$app/Contents/MacOS/WebCheck" "$pad/Contents/MacOS/WebPad"
sed 's/WebCheck/WebPad/g' "$app/Contents/Info.plist" > "$pad/Contents/Info.plist"
codesign --force --sign - "$pad"
if [[ "${WEB_CASE:-}" == all ]]; then
    for scenario in ordinary focus workflow duplicate occupied review changed voice immediate dynamic; do
        WEB_CASE="$scenario" "$app/Contents/MacOS/WebCheck" --smoke-test
    done
else
    "$app/Contents/MacOS/WebCheck" --smoke-test
fi
