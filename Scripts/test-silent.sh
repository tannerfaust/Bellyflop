#!/bin/bash
# No live audio. Default to a simulated editor. The opt-in desktop pass
# posts real input and checks a generated screen in a disposable window.
set -euo pipefail
cd "$(dirname "$0")/.."
unset BELLYFLOP_TEST_AV BELLYFLOP_TEST_EDIT BELLYFLOP_TEST_MIC BELLYFLOP_SILENT_PAD
export BELLYFLOP_WHISPER_CLI="${BELLYFLOP_WHISPER_CLI:-$PWD/.build/Bellyflop.app/Contents/MacOS/whisper-cli}"
export BELLYFLOP_WHISPER_MODEL="${BELLYFLOP_WHISPER_MODEL:-$HOME/Library/Application Support/Bellyflop/Speech/ggml-base.bin}"
if [[ ! -x "$BELLYFLOP_WHISPER_CLI" || ! -r "$BELLYFLOP_WHISPER_MODEL" ]]; then
    echo 'Build with Scripts/build.sh and install Whisper Base in Controls to run speech replay.' >&2
    exit 1
fi
case "${1:-replay}" in
    replay) unset BELLYFLOP_FIELD ;;
    desktop)
        if [[ "${BELLYFLOP_FIELD:-}" != 1 ]]; then
            echo "Real desktop check disabled. See Scripts/Field/README.md." >&2
            exit 2
        fi
        echo "Real input in a disposable window. No audio devices. Escape stops the check."
        export FIELD_BUILD_DIR="$PWD/.build/field"
        unset BELLYFLOP_FIELD_CYCLES BELLYFLOP_FIELD_FREEZE
        Scripts/Field/build.sh
        Scripts/Field/run.sh
        export BELLYFLOP_PAD="$FIELD_BUILD_DIR/FieldPad.app"
        BELLYFLOP_SILENT_PAD=1 swift test --no-parallel --filter 'silentFileToPad|noticesRealChangeWhileStartingWithoutAudio'
        exit 0
        ;;
    *) echo "Usage: Scripts/test-silent.sh [replay|desktop]" >&2; exit 2 ;;
esac
BELLYFLOP_SILENT_VOICE=1 swift test --no-parallel --filter 'SilentWorkflowTests|EverydayTypingTests|EverydayCommandsTests|SpokenShortcutTests|LaunchTests'
