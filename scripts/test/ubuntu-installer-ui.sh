#!/usr/bin/env bash
# In-app installer gate: the five installer states render to non-blank PNGs, the labels
# carry no Steam/Valve words, and the branding gate stays green. The rest of the settings
# self-test runs too; its known, unrelated failures are reported, not hidden.
set -euo pipefail
cd "$(dirname "$0")/../.."
VM=${VM:-work/out/steamac-vm}
[[ -x $VM ]] || { echo "missing $VM"; exit 1; }
OUT=$(mktemp -d "${TMPDIR:-/tmp}/munnaos-installer-ui.XXXXXX")
trap 'rm -rf "$OUT"' EXIT
LOG="$OUT/selftest.log"

"$VM" --selftest-settings --selftest-out "$OUT" >"$LOG" 2>&1 || true

# Settings: exactly the six Ubuntu-facing tabs (no Streaming/Games/Shaders).
for tab in general display mouse controller sound advanced; do
    grep -aq "settings-$tab.png .* distinct sample colours" "$LOG" \
        || { echo "installer-ui: FAIL (settings tab $tab did not render)"; exit 1; }
done
for stale in streaming games shaders; do
    if grep -aq "settings-$stale.png" "$LOG"; then
        echo "installer-ui: FAIL (the $stale settings tab is still there)"; exit 1
    fi
done

for state in welcome form download first-boot failure; do
    grep -aq "settings-installer-$state.png .* distinct sample colours" "$LOG" \
        || { echo "installer-ui: FAIL ($state did not render)"; grep -a "installer-" "$LOG" | tail -5; exit 1; }
done
grep -aq "settings-reset-progress.png .* distinct sample colours" "$LOG" \
    || { echo "installer-ui: FAIL (reset progress did not render)"; grep -a "reset-progress" "$LOG" | tail -5; exit 1; }
if grep -aq "installer-.*blank capture" "$LOG"; then
    echo "installer-ui: FAIL (blank installer state)"; exit 1
fi

known=$(grep -a "selftest-settings: FAIL:" "$LOG" | sed 's/.*FAIL: //' || true)
if [[ -n $known ]]; then
    echo "installer-ui: pre-existing settings selftest failures (not the installer): $known"
fi

bash tests/branding.sh
echo "installer-ui: PASS (5 installer states, no Steam words)"
