#!/bin/bash
# Reader-mark detection (highlighter / underline / vertical side line) and quote selection.
# Usage: bash Tests/OCRMarkDetection/run.sh [private-photo-path]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bzogak-mark-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
xcrun swiftc -O -swift-version 5 -parse-as-library \
    "$ROOT/Overline/AppLocale.swift" "$ROOT/WidgetShared/WidgetData.swift" \
    "$ROOT/Overline/OCRDocumentRecognizer.swift" "$ROOT/Overline/OCRLineJoiner.swift" \
    "$ROOT/Overline/OCRSentenceSelector.swift" "$ROOT/Overline/OCRMarkDetector.swift" \
    "$ROOT/Overline/OCRMarkSelection.swift" \
    "$ROOT/Tests/OCRMarkDetection/Runner.swift" -o "$BUILD_DIR/tests"
"$BUILD_DIR/tests" "$ROOT" "$@"
