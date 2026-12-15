#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
target="$HOME/Applications/Bellyflop.app"
if [[ -e "$target" ]]; then
    echo "Already installed. Quit Bellyflop and move its previous copy out of ~/Applications to install this build." >&2
    exit 1
fi
Scripts/build.sh
mkdir -p "$HOME/Applications"
ditto .build/Bellyflop.app "$target"
codesign --verify --strict --deep "$target"
open "$target"
