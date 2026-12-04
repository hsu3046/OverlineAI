#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bzogak-apple-ai.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
xcrun swiftc -swift-version 5 -default-isolation MainActor -target arm64-apple-macos27.0 -parse-as-library \
  "$ROOT/Overline/AppleAIConfiguration.swift" \
  "$ROOT/Overline/AppleAITaskClient.swift" \
  "$ROOT/Tests/AppleAI/Runner.swift" -o "$BUILD_DIR/tests"
"$BUILD_DIR/tests" "$@"
