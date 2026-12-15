#!/bin/bash
# Statically link the on-device speech helper. No package-manager changes.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.9.6
sha256=7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
archive=".build/whisper-$version.tar.gz"
src=".build/whisper.cpp-$version"
mkdir -p .build
if ! command -v cmake >/dev/null; then
    echo "Install CMake to include Whisper, or use WITH_WHISPER=0 Scripts/build.sh for Apple Speech only." >&2
    exit 2
fi
if [[ ! -f $archive ]]; then
    curl --fail --location --retry 3 --proto '=https' --proto-redir '=https' \
        "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v$version" -o "$archive.download"
    mv "$archive.download" "$archive"
fi
echo "$sha256  $archive" | shasum -a 256 -c -
if [[ ! -d $src ]]; then tar xzf "$archive" -C .build; fi
# CMake passes these flags through the build tool's shell.
printf -v prefix_map '%q' "-ffile-prefix-map=$PWD=."
cmake -S "$src" -B .build/whisper -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
    -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_CCACHE=OFF \
    -DWHISPER_BUILD_IS_DEV=OFF -DWHISPER_CURL=OFF \
    "-DCMAKE_C_FLAGS=$prefix_map" "-DCMAKE_CXX_FLAGS=$prefix_map"
cmake --build .build/whisper --target whisper-cli --parallel 4
