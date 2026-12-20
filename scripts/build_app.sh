#!/usr/bin/env bash
# Builds "dist/MunnaOS Desktop.app" and signs it (ad-hoc) with the virtualization entitlement.
# Must run on macOS with the Swift toolchain (Xcode Command Line Tools) installed.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/MunnaOS Desktop.app"

[ "$(uname -s)" = "Darwin" ] || { echo "build_app.sh must run on macOS." >&2; exit 1; }

swift build -c release
BIN="$(swift build -c release --show-bin-path)/MunnaOSDesktop"
[ -x "$BIN" ] || { echo "Built executable not found at $BIN" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MunnaOSDesktop"
cp packaging/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signature ("-"). Replace with a Developer ID identity for distribution.
codesign --force --sign - --entitlements packaging/Entitlements.plist "$APP"
codesign --verify --verbose=2 "$APP"
# Confirm the virtualization entitlement survived signing.
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "com.apple.security.virtualization" \
  || { echo "virtualization entitlement missing after signing" >&2; exit 1; }
echo "Built: $APP"
