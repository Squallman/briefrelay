#!/usr/bin/env bash
#
# Builds BriefRelay with SwiftPM and wraps it in a macOS app bundle:
#   build/<configuration>/BriefRelay.app
#
# The bundle is ad-hoc signed for local use only. Distribution signing, entitlements
# and notarization need an Xcode project (see ARCHITECTURE.md §21).
#
# Usage: scripts/build-app.sh [debug|release]   (default: debug)

set -euo pipefail

CONFIGURATION="${1:-debug}"
case "$CONFIGURATION" in
  debug|release) ;;
  *) echo "usage: $0 [debug|release]" >&2; exit 64 ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build --configuration "$CONFIGURATION" --product BriefRelay
BIN_DIR="$(swift build --configuration "$CONFIGURATION" --show-bin-path)"

APP="$ROOT/build/$CONFIGURATION/BriefRelay.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/BriefRelay" "$APP/Contents/MacOS/BriefRelay"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

codesign --force --sign - --timestamp=none "$APP"

echo "Built $APP"
