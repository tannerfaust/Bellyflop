#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -f "$out/replay"; rmdir "$out"' EXIT
swiftc -swift-version 6 -package-name Bellyflop -O -j 1 -whole-module-optimization -num-threads 1 \
    Sources/Flight/*.swift docs/experiments/IntentReplay.swift -o "$out/replay"
"$out/replay" docs/experiments/intents.json
