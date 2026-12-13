#!/usr/bin/env bash
# Boot the desktop flavour and require a Virtio Venus device reported by the guest.
set -euo pipefail
cd "$(dirname "$0")/../.."
VM=${VM:-work/out/steamac-vm}
IMG=${IMG:-work/out/munnaos-venus-test.img}
BASE=${BASE_IMG:-work/out/munnaos-desktop.img}
KERNEL=${KERNEL:-work/out/Image}
INITRD=${INITRD:-work/out/initramfs.cpio.gz}
LOG=${LOG:-/tmp/munnaos-venus.log}
for f in "$VM" "$BASE" "$KERNEL" "$INITRD"; do [[ -e $f ]] || { echo "missing $f"; exit 1; }; done
rm -f "$IMG" "$LOG"
"$VM" --create-ubuntu-disk "$IMG" --base-image "$BASE" --ubuntu-root-gib 32 --ubuntu-home-gib 8 >/dev/null
PORT=$((3500 + $$ % 300))
"$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$IMG" --headless \
    --ssh-port "$PORT" --log "$LOG" \
    --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/tmp/munnaos-venus-stderr.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in $(seq 1 300); do
    if grep -aq 'munnaos-gpu: vulkan' "$LOG" 2>/dev/null; then
        lines=$(grep -a 'munnaos-gpu:' "$LOG" | tail -30)
        if grep -qi 'venus' <<<"$lines" && grep -q 'dri.*card0' <<<"$lines" \
           && grep -a 'shell ' "$LOG" | grep -q -- '--mode=gdm' \
           && grep -a 'shell ' "$LOG" | grep -q 'MESA_LOADER_DRIVER_OVERRIDE=zink' \
           && grep -a 'shell ' "$LOG" | grep -q 'VK_.*99_munnaos_venus.json' \
           && grep -a 'munnaos-gpu: gl ' "$LOG" | grep -qiE 'zink|venus'; then
            echo "ubuntu-venus: PASS"
            echo "$lines"
            exit 0
        fi
        echo "ubuntu-venus: FAIL (no Venus device)"; echo "$lines"; exit 1
    fi
    if grep -aq 'MunnaOS boot failed' "$LOG" 2>/dev/null; then
        echo "ubuntu-venus: FAIL (boot error)"; tail -40 "$LOG"; exit 1
    fi
    sleep 1
done
echo "ubuntu-venus: FAIL (no GPU report in 300 s)"
grep -a 'munnaos-gpu:' "$LOG" || tail -40 "$LOG"
exit 1
