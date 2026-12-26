#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"
OUT="$ROOT/target/coverage"
mkdir -p "$OUT"
# AppKit and WebKit share the main run loop. A cold window on a hosted Mac can
# otherwise block callbacks while unrelated diagram tests count down their timeouts.
make test SWIFT_TEST_ARGS="--enable-code-coverage --no-parallel"
BIN_DIR=$(swift build --show-bin-path)
cp "$BIN_DIR/codecov/default.profdata" "$OUT/swift.profdata"
TEST_BINARY=$(find "$BIN_DIR" -path '*Tests.xctest/Contents/MacOS/*' -type f | head -n 1)
test -n "$TEST_BINARY"
xcrun llvm-cov export "$TEST_BINARY" -instr-profile="$OUT/swift.profdata" > "$OUT/swift.json"
