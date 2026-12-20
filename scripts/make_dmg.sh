#!/usr/bin/env bash
# Creates dist/MunnaOS-Desktop.dmg containing the app and an Applications shortcut.
# Must run on macOS after scripts/build_app.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/MunnaOS Desktop.app"
OUT="dist/MunnaOS-Desktop.dmg"
[ "$(uname -s)" = "Darwin" ] || { echo "make_dmg.sh must run on macOS." >&2; exit 1; }
[ -d "$APP" ] || { echo "Run scripts/build_app.sh first." >&2; exit 1; }
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT"
hdiutil create -volname "MunnaOS Desktop" -srcfolder "$STAGE" -ov -format UDZO "$OUT"
[ -f "$OUT" ] || { echo "DMG was not created." >&2; exit 1; }
echo "Built: $OUT"
