#!/bin/bash
# Deterministic checks by default. `--live` also runs the production correction path on this Mac's
# on-device model (exit 2 when the model is unavailable, 1 when no expected fix is applied).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bzogak-local-ocr.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
xcrun swiftc -swift-version 5 -target arm64-apple-macos27.0 -parse-as-library \
  "$ROOT/Overline/OCRCorrectionPlan.swift" \
  "$ROOT/Overline/AutomaticOCRCorrectionValidator.swift" \
  "$ROOT/Overline/LocalOCRCorrectionService.swift" \
  "$ROOT/Tests/LocalOCRCorrection/Runner.swift" \
  -o "$BUILD_DIR/tests"
"$BUILD_DIR/tests" "$@"
