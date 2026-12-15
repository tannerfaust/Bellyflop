#!/bin/bash
# No live audio or UI. Render synthetic speech to disk, then replay into a
# disposable editor. Also exercises approved commands and target changes.
set -euo pipefail
cd "$(dirname "$0")/.."
unset BELLYFLOP_TEST_AV BELLYFLOP_TEST_EDIT BELLYFLOP_TEST_MIC BELLYFLOP_FIELD
export BELLYFLOP_WHISPER_CLI="${BELLYFLOP_WHISPER_CLI:-$PWD/.build/Bellyflop.app/Contents/MacOS/whisper-cli}"
export BELLYFLOP_WHISPER_MODEL="${BELLYFLOP_WHISPER_MODEL:-$HOME/Library/Application Support/Bellyflop/Speech/ggml-base.bin}"
if [[ ! -x "$BELLYFLOP_WHISPER_CLI" || ! -r "$BELLYFLOP_WHISPER_MODEL" ]]; then
    echo 'Build with Scripts/build.sh and install Whisper Base in Controls to run speech replay.' >&2
    exit 1
fi
BELLYFLOP_SILENT_VOICE=1 swift test --no-parallel --filter 'SilentWorkflowTests|EverydayTypingTests|EverydayCommandsTests|SpokenShortcutTests|LaunchTests'
