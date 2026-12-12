#!/usr/bin/env bash
# A disk whose root is junk must fail clearly (recovery shell), not hang.
set -euo pipefail
cd "$(dirname "$0")/../.."
VM=${VM:-work/out/steamac-vm}
IMG=${IMG:-work/out/munnaos-negative.img}
LOG=${LOG:-/tmp/munnaos-negative.log}
JUNK=${JUNK:-/tmp/munnaos-junk-base.img}
for f in "$VM" work/out/Image work/out/initramfs.cpio.gz; do [[ -e $f ]] || { echo "missing $f"; exit 1; }; done
rm -f "$IMG" "$LOG" "$JUNK"
dd if=/dev/zero of="$JUNK" bs=1048576 count=8 2>/dev/null
"$VM" --create-ubuntu-disk "$IMG" --base-image "$JUNK" --ubuntu-root-gib 8 --ubuntu-home-gib 8 >/dev/null
PORT=$((3100 + $$ % 300))
"$VM" --kernel work/out/Image --initrd work/out/initramfs.cpio.gz --disk "$IMG" \
    --headless --ssh-port "$PORT" --log "$LOG" \
    --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in $(seq 1 90); do
    if grep -q 'MunnaOS boot failed' "$LOG" 2>/dev/null; then
        echo "ubuntu-boot-negative: PASS (recovery shell)"
        exit 0
    fi
    sleep 1
done
echo "ubuntu-boot-negative: FAIL"; tail -30 "$LOG" 2>/dev/null; exit 1
