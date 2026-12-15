#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION=release WITH_WHISPER=1 Scripts/build.sh
app=".build/Bellyflop.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
name="Bellyflop-$version-$(uname -m)"
mkdir -p .build/distribution
out=".build/distribution/$name.zip"
/usr/bin/ditto -c -k --norsrc --noextattr --keepParent "$app" "$out"
check="$(mktemp -d)"
trap 'rm -rf "$check"' EXIT
ditto -x -k "$out" "$check"
codesign --verify --deep --strict "$check/Bellyflop.app"
for file in Bellyflop whisper-cli; do
    binary="$check/Bellyflop.app/Contents/MacOS/$file"
    if strings "$binary" | grep -F '/Users/' >/dev/null; then
        echo "Refusing to distribute a binary with absolute home paths." >&2
        exit 1
    fi
    if otool -L "$binary" | grep -E '^[[:space:]]+/(opt|usr/local)/' >/dev/null; then
        echo "Non-system dependency in $file" >&2
        exit 1
    fi
done
cd .build/distribution
shasum -a 256 "$name.zip" > "$name.zip.sha256"
shasum -a 256 -c "$name.zip.sha256"
