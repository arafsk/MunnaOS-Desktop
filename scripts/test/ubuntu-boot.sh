#!/usr/bin/env bash
# Boot the Ubuntu guest to a login prompt under libkrun.
set -euo pipefail
cd "$(dirname "$0")/../.."

VM=${VM:-work/out/steamac-vm}
IMG=${IMG:-work/out/munnaos-test.img}
BASE=${BASE_IMG:-work/out/munnaos-base.img}
KERNEL=${KERNEL:-work/out/Image}
INITRD=${INITRD:-work/out/initramfs.cpio.gz}
LOG=${LOG:-/tmp/munnaos-boot.log}

for f in "$VM" "$BASE" "$KERNEL" "$INITRD"; do
    [[ -e $f ]] || { echo "missing $f"; exit 1; }
done

rm -f "$IMG" "$LOG"
"$VM" --create-ubuntu-disk "$IMG" --base-image "$BASE" --ubuntu-root-gib 32 --ubuntu-home-gib 8 >/dev/null

PORT=$((2200 + $$ % 500))
"$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$IMG" --headless --ssh-port "$PORT" \
    --log "$LOG" --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" \
    >/tmp/munnaos-boot-stderr.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

login=0
for _ in $(seq 1 150); do
    grep -q 'munnaos login:' "$LOG" 2>/dev/null && login=1
    if [[ $login == 1 ]] && grep -q 'munnaos: network up' "$LOG" 2>/dev/null; then
        echo "ubuntu-boot: PASS (login prompt, network up)"
        exit 0
    fi
    if grep -q 'MunnaOS boot failed' "$LOG" 2>/dev/null; then
        echo "ubuntu-boot: FAIL (boot error)"
        tail -40 "$LOG"
        exit 1
    fi
    sleep 1
done

echo "ubuntu-boot: FAIL (no login prompt or no network in 150 s)"
tail -60 "$LOG" 2>/dev/null || true
exit 1
