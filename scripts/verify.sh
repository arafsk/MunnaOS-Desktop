#!/usr/bin/env bash
# Runs every check. Prints PASS/FAIL per step; exits non-zero if any fail.
cd "$(dirname "$0")/.." || exit 1
fail=0
LOG="${TMPDIR:-/tmp}/munna-verify.log"
step() { local name="$1"; shift; if "$@" >"$LOG" 2>&1; then echo "PASS: $name"; else echo "FAIL: $name"; tail -n 25 "$LOG"; fail=1; fi; }
# Swift test output is long; show only the failing test names and assertion lines.
swift_test_step() { local name="$1"; shift; if "$@" >"$LOG" 2>&1; then echo "PASS: $name"; else echo "FAIL: $name"; grep -E "error:|Test Case .* failed|XCTAssert|failed \(|Executed [0-9]+ tests" "$LOG" | head -n 60; echo "(full log: $LOG)"; fail=1; fi; }

step "scripts are valid shell" bash -c 'for f in scripts/*.sh base-image/*.sh; do bash -n "$f" || exit 1; done'

step "JSON files are valid" bash -c 'python3 -c "import json; [json.load(open(f)) for f in [\"opencode.json\"]]"'

step "plist files are valid" python3 -c '
import plistlib
for f in ["packaging/Info.plist", "packaging/Entitlements.plist"]:
    with open(f, "rb") as fh:
        data = plistlib.load(fh)
    assert isinstance(data, dict), f
'

step "base image manifest tests" python3 base-image/test_make_manifest.py

step "required base image files exist" bash -c '
for f in base-image/build-ubuntu-arm64.sh base-image/make-overlay-template.sh \
         base-image/make_manifest.py base-image/rootfs-overlay/etc/systemd/system/mnt-macshare.mount \
         base-image/rootfs-overlay/etc/systemd/system/munna-resize-overlay.service; do
  [ -f "$f" ] || { echo "missing $f"; exit 1; }
done
'

# systemd ignores/refuses a .mount unit whose file name is not derived from its Where= path.
step "mount unit name matches Where path" bash -c '
unit="base-image/rootfs-overlay/etc/systemd/system/mnt-macshare.mount"
where=$(sed -n "s/^Where=//p" "$unit")
expected="$(printf "%s" "${where#/}" | tr "/" "-").mount"
[ "$(basename "$unit")" = "$expected" ] || { echo "unit $(basename "$unit") != $expected for Where=$where"; exit 1; }
grep -q "^What=macshare$" "$unit" || { echo "What= is not macshare"; exit 1; }
'

step "required source and doc files exist" bash -c '
for f in Sources/MunnaCore/UpdateChecker.swift Sources/MunnaOSDesktop/AppModel.swift \
         docs/09-USER-GUIDE.md docs/10-TROUBLESHOOTING.md LICENSE; do
  [ -s "$f" ] || { echo "missing or empty: $f"; exit 1; }
done
'

if [ "$(uname -s)" = "Darwin" ]; then
  step "plutil lint" plutil -lint packaging/Info.plist packaging/Entitlements.plist
  step "swift build" swift build
  swift_test_step "swift test" swift test
  step "app bundle builds and signs" scripts/build_app.sh
else
  if command -v swift >/dev/null 2>&1; then
    swift_test_step "swift test (MunnaCore, Linux)" swift test
  else
    echo "SKIP: Swift tests (swift not installed on this Linux machine)"
  fi
fi

[ "$fail" = 0 ] && echo "ALL CHECKS PASSED" || { echo "SOME CHECKS FAILED"; exit 1; }
