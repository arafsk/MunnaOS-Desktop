#!/usr/bin/env bash
# CLI install gate: prepare a disk + config disk from a file:// manifest without booting,
# then (SLOW=1) run the whole first-boot install and wait for GDM. Records wall time.
set -euo pipefail
cd "$(dirname "$0")/../.."
VM=${VM:-work/out/steamac-vm}
[[ -x $VM ]] || { echo "missing $VM"; exit 1; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/munnaos-install-cli.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

CONFIG='{"user":"munnaos","password":"munnaos","hostname":"munnaos","timezone":"UTC","keymap":"us","locale":"en_US.UTF-8"}'

# --- fast path: a 16 MiB fixture, no kernel, no boot -----------------------------------
python3 - "$TMP/base.img" <<'PY'
import sys
size = 16 << 20
data = bytearray(size)
data[0:4096] = (b"MUNNAOS-FIXTURE" * 256)[:4096]
data[-4096:] = (b"END-FIXTURE" * 372)[:4096]
open(sys.argv[1], "wb").write(data)
PY
zstd -3 -q -f "$TMP/base.img" -o "$TMP/base.img.zst"
sha=$(shasum -a 256 "$TMP/base.img.zst" | cut -d' ' -f1)
cat > "$TMP/UbuntuImage.json" <<JSON
{"release":"test","url":"file://$TMP/base.img.zst","sha256":"$sha","bytes":16777216}
JSON

DISK="$TMP/munnaos.img"
out=$("$VM" --install-ubuntu "$DISK" --image-manifest "$TMP/UbuntuImage.json" --config "$CONFIG" \
    --ubuntu-root-gib 8 --ubuntu-home-gib 8)
grep -qx 'install: 100' <<<"$out" || { echo "install-cli: FAIL (no 'install: 100')"; echo "$out"; exit 1; }
[[ -f $DISK ]] || { echo "install-cli: FAIL (no disk)"; exit 1; }
[[ -f $DISK.config ]] || { echo "install-cli: FAIL (no config disk)"; exit 1; }
[[ ! -e $DISK.installing && ! -e $DISK.config.installing ]] || { echo "install-cli: FAIL (temp files left)"; exit 1; }

python3 - "$DISK" "$DISK.config" "$TMP/base.img" <<'PY'
import json, os, struct, sys
disk, cfg, base = sys.argv[1:4]
size = os.path.getsize(disk)
want = (2048 + (8 << 21) + (8 << 21) + 2048) * 512
assert size == want, f"disk is {size} bytes, expected {want}"
with open(disk, "rb") as f:
    f.seek(512)
    assert f.read(8) == b"EFI PART", "no protective GPT header"
    f.seek(1 << 20)
    head = f.read(4096)
assert head == open(base, "rb").read(4096), "fixture head missing from the root partition"
raw = open(cfg, "rb").read()
assert raw[:8] == b"MUNNAOS1", "config disk magic"
n = struct.unpack(">I", raw[8:12])[0]
obj = json.loads(raw[12:12 + n])
assert obj["user"] == "munnaos" and obj["hostname"] == "munnaos", obj
PY

# Refuse to overwrite an existing install without --force; then replace it.
if "$VM" --install-ubuntu "$DISK" --image-manifest "$TMP/UbuntuImage.json" --config "$CONFIG" \
    --ubuntu-root-gib 8 --ubuntu-home-gib 8 >"$TMP/refuse.log" 2>&1; then
    echo "install-cli: FAIL (overwrote $DISK without --force)"; exit 1
fi
grep -q -- '--force' "$TMP/refuse.log" || { echo "install-cli: FAIL (no --force hint)"; cat "$TMP/refuse.log"; exit 1; }
"$VM" --install-ubuntu "$DISK" --image-manifest "$TMP/UbuntuImage.json" --config "$CONFIG" \
    --ubuntu-root-gib 8 --ubuntu-home-gib 8 --force >/dev/null
echo "install-cli: fast path ok"

# --- SLOW=1: the real base image, first boot installs, second boot reaches GDM ---------
if [[ ${SLOW:-0} == 1 ]]; then
    BASE_IMG=${BASE_IMG:-work/out/munnaos-base.img}
    KERNEL=${KERNEL:-work/out/Image}
    INITRD=${INITRD:-work/out/initramfs.cpio.gz}
    ZST=${ZST:-work/out/munnaos-base.img.zst}
    for f in "$BASE_IMG" "$KERNEL" "$INITRD"; do [[ -e $f ]] || { echo "missing $f"; exit 1; }; done
    [[ -f $ZST ]] || { echo "missing $ZST (run scripts/release-image.sh)"; exit 1; }
    ZST="$(cd "$(dirname "$ZST")" && pwd)/$(basename "$ZST")"

    SLOW_DISK="$TMP/slow.img"
    SLOW_CFG="$SLOW_DISK.config"
    LOG="$TMP/install.log"
    LOG2="$TMP/boot2.log"
    sha=$(shasum -a 256 "$ZST" | cut -d' ' -f1)
    bytes=$(wc -c < "$BASE_IMG" | tr -d ' ')
    cat > "$TMP/slow.json" <<JSON
{"release":"26.04.1","url":"file://$ZST","sha256":"$sha","bytes":$bytes}
JSON

    started=$SECONDS
    "$VM" --install-ubuntu "$SLOW_DISK" --image-manifest "$TMP/slow.json" --config "$CONFIG" \
        --ubuntu-root-gib 32 --ubuntu-home-gib 32 > "$TMP/slow-install.log"

    start() { # log, port
        if [[ -e $SLOW_CFG ]]; then
            "$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$SLOW_DISK" --disk "$SLOW_CFG:ro" \
                --headless --ssh-port "$2" --log "$1" \
                --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
        else
            "$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$SLOW_DISK" \
                --headless --ssh-port "$2" --log "$1" \
                --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
        fi
        echo $!
    }

    pid=$(start "$LOG" 4103)
    trap 'kill "$pid" 2>/dev/null || true; rm -rf "$TMP"' EXIT
    for _ in $(seq 1 2400); do
        grep -aq 'munnaos-install: done' "$LOG" 2>/dev/null && break
        grep -aq 'munnaos-install: failed' "$LOG" 2>/dev/null && {
            echo "install-cli: FAIL (installer)"; grep -a 'munnaos-install:' "$LOG" | tail -10; exit 1; }
        sleep 1
    done
    grep -aq 'munnaos-install: done' "$LOG" || { echo "install-cli: FAIL (timeout)"; exit 1; }
    kill "$pid" 2>/dev/null || true; sleep 3
    pkill -f "host/bin/gvproxy" 2>/dev/null || true

    # The app deletes the transient config disk once the install VM exits.
    rm -f "$SLOW_CFG"
    [[ ! -e $SLOW_CFG ]] || { echo "install-cli: FAIL (config disk survived)"; exit 1; }

    pid=$(start "$LOG2" 4104)
    trap 'kill "$pid" 2>/dev/null || true; rm -rf "$TMP"' EXIT
    found=0
    for _ in $(seq 1 300); do
        grep -aq 'gdm-greeter' "$LOG2" 2>/dev/null && { found=1; break; }
        sleep 1
    done
    [[ $found == 1 ]] || { echo "install-cli: FAIL (no GDM after install)"; tail -40 "$LOG2"; exit 1; }
    echo "install-cli: SLOW PASS (install + GDM in $((SECONDS - started))s)"
fi
