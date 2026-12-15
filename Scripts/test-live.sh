#!/bin/bash
# Local model tests use generated fixtures. Opt into real inputs separately.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -m)" != arm64 ]]; then
    echo "Local Live requires Apple silicon." >&2
    exit 1
fi
case "${1:-model}" in
    model)
        BELLYFLOP_TEST_LIVE=1 swift test --filter LiveProofTests
        ;;
    microphone)
        echo "Playing a short question and checking microphone input with local Gemma."
        BELLYFLOP_TEST_MIC=1 swift test --filter LiveHardwareTests
        ;;
    desktop)
        if [[ "${BELLYFLOP_FIELD:-}" != 1 ]]; then
            echo "Read Scripts/Field/README.md and set BELLYFLOP_FIELD=1 for the real desktop test." >&2
            exit 2
        fi
        echo "Keep the pointer still. The disposable pad opens several times. Escape cancels the current check."
        export FIELD_BUILD_DIR="$PWD/.build/field"
        Scripts/Field/build.sh
        Scripts/Field/run.sh
        export BELLYFLOP_PAD="$FIELD_BUILD_DIR/FieldPad.app"
        BELLYFLOP_TEST_AV=1 BELLYFLOP_TEST_EDIT=1 swift test --filter LiveFieldTests
        ;;
    *)
        echo "Usage: Scripts/test-live.sh [model|microphone|desktop]" >&2
        exit 2
        ;;
esac
