#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bzogak-passage-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library "$ROOT/Overline/OCRPassageContinuity.swift" \
    "$ROOT/Tests/PassageContinuity/ContinuityTests.swift" -o "$BUILD_DIR/tests"
"$BUILD_DIR/tests"
