#!/usr/bin/env bash
# Branding and Steam-remnant gate for MunnaOS Desktop.
# Exit 0 only when the tree carries the MunnaOS identity and no Steam product
# code, Valve keys or telemetry endpoints remain.
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0
say() { echo "FAIL: $*"; fail=1; }

# --- Identity -----------------------------------------------------------------
plist=host/launcher/Info.plist
[[ -f $plist ]] || say "missing $plist"
if [[ -f $plist ]]; then
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" == "com.arafsk.munnaos" ]] \
        || say "bundle id is not com.arafsk.munnaos"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$plist")" == "MunnaOS Desktop" ]] \
        || say "bundle name is not MunnaOS Desktop"
fi

# --- Steam product remnants ---------------------------------------------------
gap=$(grep -rInE 'FX Steam Launcher|es\.fxgam\.steamac|SteamOSLicense|RaucBundle' \
    --include='*.swift' --include='*.plist' --include='*.sh' --include='*.md' \
    --exclude-dir=.git --exclude-dir=.superpowers --exclude=LICENSE --exclude=NOTICE . || true)
if [[ -n $gap ]]; then say "Steam/SteamOS remnants:"; echo "$gap"; fi

# --- Valve keys and media -----------------------------------------------------
[[ ! -e scripts/keys ]] || say "Valve signing keys still present (scripts/keys)"
if grep -rIl 'Valve Corporation' docs/media 2>/dev/null | grep -q .; then
    say "Steam/Valve media still present under docs/media"
fi

# --- Telemetry and Steam endpoints -------------------------------------------
hits=$(grep -rInE 'sentry\.fxgam\.es|steamcommunity|steampowered|sentry-cocoa' \
    --include='*.swift' --include='*.sh' --include='*.md' --include='Package.swift' \
    --exclude-dir=.git --exclude-dir=.superpowers . || true)
if [[ -n $hits ]]; then say "telemetry/Steam endpoints:"; echo "$hits"; fi

exit "$fail"
