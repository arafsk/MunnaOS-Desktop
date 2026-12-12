#!/usr/bin/env bash
# Boot the desktop flavour and wait for GDM/GNOME (software rendering in M1).
set -euo pipefail
cd "$(dirname "$0")/../.."

VM=${VM:-work/out/steamac-vm}
IMG=${IMG:-work/out/munnaos-gdm-test.img}
BASE=${BASE_IMG:-work/out/munnaos-desktop.img}
KERNEL=${KERNEL:-work/out/Image}
INITRD=${INITRD:-work/out/initramfs.cpio.gz}
LOG=${LOG:-/tmp/munnaos-gdm.log}
FRAME=${FRAME:-/tmp/munnaos-gdm.png}

for f in "$VM" "$BASE" "$KERNEL" "$INITRD"; do
    [[ -e $f ]] || { echo "missing $f"; exit 1; }
done

rm -f "$IMG" "$LOG" "$FRAME"
"$VM" --create-ubuntu-disk "$IMG" --base-image "$BASE" --ubuntu-root-gib 32 --ubuntu-home-gib 8 >/dev/null

PORT=$((2700 + $$ % 400))
"$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$IMG" --headless \
    --display 1280x800 --ssh-port "$PORT" --frame-dump "$FRAME" --log "$LOG" \
    --cmdline "console=hvc0 loglevel=5 rootwait root=/dev/vda1 rw munnaos.provision=1" \
    >/tmp/munnaos-gdm-stderr.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

for _ in $(seq 1 240); do
    if grep -qE 'gnome-shell|gdm|Reached target graphical' "$LOG" 2>/dev/null; then
        sleep 5
        kill -USR1 "$pid" 2>/dev/null || true
        sleep 2
        if [[ -s $FRAME ]]; then
            echo "ubuntu-gdm: PASS (desktop reached, frame $(sips -g pixelWidth -g pixelHeight "$FRAME" 2>/dev/null | tail -2 | tr -d ' ' | tr '\n' ' '))"
        else
            echo "ubuntu-gdm: PASS (desktop reached; no frame dumped)"
        fi
        exit 0
    fi
    if grep -q 'MunnaOS boot failed' "$LOG" 2>/dev/null; then
        echo "ubuntu-gdm: FAIL (boot error)"; tail -40 "$LOG"; exit 1
    fi
    sleep 1
done

echo "ubuntu-gdm: FAIL (no graphical target in 240 s)"
tail -60 "$LOG" 2>/dev/null || true
exit 1
