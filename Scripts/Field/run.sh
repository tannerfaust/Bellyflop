#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ "${BELLYFLOP_FIELD:-}" != 1 ]]; then
    echo "Real desktop check disabled. See Scripts/Field/README.md." >&2
    exit 2
fi
exec "${FIELD_BUILD_DIR:-.build/field}/FieldRunner.app/Contents/MacOS/FieldRunner"
