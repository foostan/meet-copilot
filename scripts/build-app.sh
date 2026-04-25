#!/usr/bin/env bash
# Build the MeetCopilot SwiftPM executable and wrap it in a minimal .app
# bundle so that ScreenCaptureKit and microphone permission prompts work
# correctly. Ad-hoc signs the bundle so permissions persist across runs.
#
# Usage:
#   scripts/build-app.sh           # debug build
#   CONFIG=release scripts/build-app.sh
#
# Requires: a real macOS host with the Swift toolchain installed.

set -euo pipefail

CONFIG="${CONFIG:-debug}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! command -v swift >/dev/null 2>&1; then
    echo "error: 'swift' not found. Install Xcode or the Swift toolchain." >&2
    exit 1
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: this app only builds on macOS (current: $(uname -s))." >&2
    exit 1
fi

echo "==> swift build -c $CONFIG --product MeetCopilot"
swift build -c "$CONFIG" --product MeetCopilot

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)"
EXEC="$BIN_PATH/MeetCopilot"
if [[ ! -x "$EXEC" ]]; then
    echo "error: built binary not found at $EXEC" >&2
    exit 1
fi

APP_DIR="$ROOT/build/MeetCopilot.app"
echo "==> assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$EXEC" "$APP_DIR/Contents/MacOS/MeetCopilot"
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

# PkgInfo (optional but expected by some Apple tooling)
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

echo "==> ad-hoc codesigning"
codesign \
    --force \
    --deep \
    --sign - \
    --options runtime \
    --entitlements "$ROOT/Resources/MeetCopilot.entitlements" \
    "$APP_DIR"

echo
echo "Built: $APP_DIR"
echo
echo "Run with:"
echo "  open '$APP_DIR'"
echo
echo "First launch will prompt for Screen Recording permission when you"
echo "press Start (required for ScreenCaptureKit window capture used by"
echo "the caption OCR pipeline)."
