#!/bin/bash
# Opt-in developer checks. Downloads two temporary, verified assets and uses
# a synthetic Keychain item. Does not request microphone or screen permission.
set -euo pipefail
cd "$(dirname "$0")/.."
speech="$HOME/Library/Application Support/Bellyflop/Speech/ggml-base.bin"
if [[ ! -f "$speech" ]]; then
    echo "First install Whisper Base in Bellyflop Controls." >&2
    exit 1
fi
Scripts/build.sh
testdir="$(mktemp -d)"
trap 'rm -rf "$testdir"' EXIT
say -v Samantha -o "$testdir/calculator.wav" --file-format=WAVE --data-format=LEI16@16000 \
    'Please open the calculator on my computer.'
export BELLYFLOP_WHISPER_CLI="$PWD/.build/Bellyflop.app/Contents/MacOS/whisper-cli"
export BELLYFLOP_WHISPER_MODEL="$speech"
export BELLYFLOP_WHISPER_WAV="$testdir/calculator.wav"
export BELLYFLOP_TEST_KEYCHAIN=1 BELLYFLOP_TEST_INSTALL=1
swift test
app=".build/Bellyflop.app/Contents/MacOS/Bellyflop"
"$app" --smoke-test
"$app" --check-local
"$app" --render "$testdir/rendered"
