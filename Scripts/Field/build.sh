#!/bin/bash
# Compile both test-only .app bundles. This script never opens either one.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="${FIELD_BUILD_DIR:-.build/field}"
mkdir -p "$root"
root="$(cd "$root" && pwd)"
scratch="$root/swiftpm"
swift build --scratch-path "$scratch" --target Desktop -Xswiftc -DFIELD_DIAGNOSTICS
bin="$(swift build --scratch-path "$scratch" --show-bin-path)"
compile=(xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macosx14.0" -parse-as-library)
objects=("$bin/Desktop.o" "$bin/Flight.o")
if [[ ! -f "$bin/Desktop.o" ]]; then
    objects=("$bin"/Desktop.build/*.swift.o "$bin"/Flight.build/*.swift.o)
fi
for name in FieldPad FieldRunner; do
    app="$root/$name.app"
    mkdir -p "$app/Contents/MacOS"
    if [[ "$name" == FieldPad ]]; then
        "${compile[@]}" -D FIELD_PAD Scripts/Field/Field{Routine,Pad}.swift -o "$app/Contents/MacOS/$name"
    else
        "${compile[@]}" -I "$bin" -I "$bin/Modules" "${objects[@]}" \
            Scripts/Field/Field{Routine,Main}.swift -o "$app/Contents/MacOS/$name"
    fi
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>org.bellyflop.$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
    plutil -lint "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
    codesign --verify --strict --deep "$app"
    echo "Built $app"
done
