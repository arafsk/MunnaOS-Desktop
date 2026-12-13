#!/usr/bin/env bash
# Prepare a disk the app finds, then launch MunnaOS Desktop with the Ubuntu
# desktop flavour (GDM, software rendering). One command for a usable build.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="work/out/MunnaOS Desktop.app"
VM="work/out/steamac-vm"
BASE="work/out/munnaos-desktop.img"
DISK="$HOME/Library/Application Support/com.arafsk.munnaos/munnaos.img"

for f in "$APP" "$VM" "$BASE"; do
    [[ -e $f ]] || { echo "missing $f" >&2; echo "run: ./build.sh && ./scripts/build-image.sh desktop" >&2; exit 1; }
done

mkdir -p "$(dirname "$DISK")"
if [[ ! -f $DISK ]]; then
    echo "creating $DISK (32 GiB root + 32 GiB home, sparse)…"
    "$VM" --create-ubuntu-disk "$DISK" --base-image "$BASE" \
        --ubuntu-root-gib 32 --ubuntu-home-gib 32
fi

echo "Launching MunnaOS Desktop — log in as munnaos / munnaos"
open "$APP"
