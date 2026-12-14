#!/usr/bin/env bash
# Slow gate: first boot with a config disk installs the desktop and reboots;
# the next boot reaches GDM. Needs network and ~25 minutes.
set -euo pipefail
cd "$(dirname "$0")/../.."
VM=${VM:-work/out/steamac-vm}
IMG=${IMG:-/tmp/munnaos-install.img}
CFG=${CFG:-/tmp/munnaos-config.disk}
BASE=${BASE_IMG:-work/out/munnaos-base.img}
KERNEL=${KERNEL:-work/out/Image}
INITRD=${INITRD:-work/out/initramfs.cpio.gz}
LOG=${LOG:-/tmp/munnaos-install.log}
LOG2=${LOG2:-/tmp/munnaos-install-boot2.log}
for f in "$VM" "$BASE" "$KERNEL" "$INITRD"; do [[ -e $f ]] || { echo "missing $f"; exit 1; }; done
rm -f "$IMG" "$CFG" "$LOG" "$LOG2"
"$VM" --create-ubuntu-disk "$IMG" --base-image "$BASE" --ubuntu-root-gib 32 --ubuntu-home-gib 32 >/dev/null
python3 - "$CFG" <<'PY'
import json, struct, sys
cfg = {"user":"munnaos","password":"munnaos","hostname":"munnaos",
       "timezone":"UTC","keymap":"us","locale":"en_US.UTF-8",
       "test_marker":"m3-reset-marker"}
data = json.dumps(cfg).encode()
payload = b"MUNNAOS1" + struct.pack(">I", len(data)) + data
payload += b"\0" * max(0, 4096 - len(payload))
open(sys.argv[1], "wb").write(payload)
PY

start() { # log, config?
    local log=$1 cfg=$2 port=$3
    if [[ -n $cfg ]]; then
        "$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$IMG" --disk "$cfg:ro" \
            --headless --ssh-port "$port" --log "$log" \
            --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
    else
        "$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$IMG" \
            --headless --ssh-port "$port" --log "$log" \
            --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
    fi
    echo $!
}

pid=$(start "$LOG" "$CFG" 4101)
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in $(seq 1 2400); do
    if grep -aq 'munnaos-install: done' "$LOG" 2>/dev/null; then break; fi
    if grep -aq 'munnaos-install: failed' "$LOG" 2>/dev/null; then
        echo "ubuntu-install: FAIL (installer)"; grep -a 'munnaos-install:' "$LOG" | tail -10; exit 1
    fi
    sleep 1
done
grep -aq 'munnaos-install: done' "$LOG" || { echo "ubuntu-install: FAIL (timeout)"; grep -a 'munnaos-install:' "$LOG" | tail -10; exit 1; }
# The first user is the administrator (sudo/adm), and the long apt phase reports progress.
grep -a 'munnaos-install: user ' "$LOG" | grep -q sudo || { echo "ubuntu-install: FAIL (user is not in sudo)"; grep -a 'munnaos-install: user ' "$LOG"; exit 1; }
grep -aq 'munnaos-install: [0-9]* Installing desktop' "$LOG" || { echo "ubuntu-install: FAIL (no apt progress lines)"; exit 1; }
echo "ubuntu-install: first boot installed (user in sudo, apt progress seen)"
kill "$pid" 2>/dev/null || true; sleep 3
pkill -f "host/bin/gvproxy" 2>/dev/null || true

pid=$(start "$LOG2" "" 4102)
for _ in $(seq 1 300); do
    grep -aq 'gdm-greeter' "$LOG2" 2>/dev/null && { echo "ubuntu-install: PASS (GDM after install)"; exit 0; }
    sleep 1
done
echo "ubuntu-install: FAIL (no GDM after install)"; tail -40 "$LOG2"; exit 1
