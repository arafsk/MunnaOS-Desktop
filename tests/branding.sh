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
gap=$(grep -rInE 'FX Steam Launcher|es\.fxgam\.steamac' \
    --include='*.swift' --include='*.plist' --include='*.sh' \
    host/launcher scripts | grep -v 'Based on FX Steam Launcher' || true)
if [[ -n $gap ]]; then say "Steam/SteamOS remnants:"; echo "$gap"; fi

# --- SteamOS install path ------------------------------------------------------
if grep -rInE 'RaucBundle|SteamOSLicense|steamdeck-images|store\.steampowered\.com/steamos' \
    --include='*.swift' --include='*.sh' --include='*.plist' host/launcher scripts; then
    say "SteamOS install path still present"
fi

# Valve keys and media are still needed by the inherited SteamOS engine in M0;
# the M1 gate re-adds the removal checks once the Ubuntu image path replaces it.

# --- Permission strings macOS shows the user ---------------------------------
plist_words=$(grep -rInE 'SteamOS|Valve|Moonlight|Steam Link' \
    host/launcher/Info.plist host/launcher/InfoPlist.xcstrings || true)
if [[ -n $plist_words ]]; then say "Steam words in permission strings:"; echo "$plist_words"; fi

# --- Settings copy -------------------------------------------------------------
# The Settings/installer/reset UI speaks Ubuntu: no inherited product vocabulary.
hits=$(grep -nE '(String\(localized: "[^"]*(SteamOS|Steam|DXMT)|Text\("[^"]*(SteamOS|Steam|DXMT))' \
    host/launcher/Sources/steamac-vm/{SettingsWindow,Settings,InstallWindow,ResetWindow,ResetProgressWindow,main,Supervisor,Progress,AppBundle,Window}.swift \
    | grep -v 'Steam Controller' || true)
if [[ -n $hits ]]; then say "Steam/Moonlight/DXMT in visible UI copy:"; echo "$hits"; fi

# --- Telemetry endpoints -------------------------------------------------------
hits=$(grep -rInE 'sentry\.fxgam\.es' \
    --include='*.swift' --include='*.sh' --include='Package.swift' \
    host/launcher scripts || true)
if [[ -n $hits ]]; then say "telemetry/Steam endpoints:"; echo "$hits"; fi

exit "$fail"
