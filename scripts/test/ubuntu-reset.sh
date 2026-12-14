#!/usr/bin/env bash
# Reset gate: rebuild root from the base image, keep the GPT and home untouched.
# The fast path needs no VM; SLOW=1 also installs, resets, and boots to GDM with a marker
# written by the guest in /home.
set -euo pipefail
cd "$(dirname "$0")/../.."
VM=${VM:-work/out/steamac-vm}
[[ -x $VM ]] || { echo "missing $VM"; exit 1; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/munnaos-reset.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

CONFIG='{"user":"munnaos","password":"munnaos","hostname":"munnaos","timezone":"UTC","keymap":"us","locale":"en_US.UTF-8","test_marker":"m3-reset-marker"}'
ROOT_START=$((1 << 20))
ROOT_BYTES=$((8 << 30))
HOME_START=$((ROOT_START + ROOT_BYTES))

python3 - "$TMP/base.img" <<'PY'
import sys
size = 16 << 20
data = bytearray(size)
data[0:4096] = (b"MUNNAOS-BASE" * 256)[:4096]
data[-4096:] = (b"BASE-END" * 372)[:4096]
open(sys.argv[1], "wb").write(data)
PY
zstd -3 -q -f "$TMP/base.img" -o "$TMP/base.img.zst"
sha=$(shasum -a 256 "$TMP/base.img.zst" | cut -d' ' -f1)
cat > "$TMP/UbuntuImage.json" <<JSON
{"release":"test","url":"file://$TMP/base.img.zst","sha256":"$sha","bytes":16777216}
JSON

DISK="$TMP/munnaos.img"
"$VM" --install-ubuntu "$DISK" --image-manifest "$TMP/UbuntuImage.json" --config "$CONFIG" \
    --ubuntu-root-gib 8 --ubuntu-home-gib 8 >/dev/null
rm -f "$DISK.config"   # a reset must create a fresh one

python3 - "$DISK" "$TMP/base.img" "$ROOT_START" "$HOME_START" <<'PY'
import os, sys
disk, base, root_start, home_start = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
with open(disk, "r+b") as f:
    f.seek(0); gpt = f.read(34 * 512)
    f.seek(-33 * 512, os.SEEK_END); gpt += f.read(33 * 512)
    f.seek(root_start); f.write(b"\xee" * (1 << 20))          # an "old system"
    f.seek(home_start); f.write((b"HOME-DATA" * 512)[:4096])    # user files
open(disk + ".gpt", "wb").write(gpt)
PY

"$VM" --reset-ubuntu "$DISK" --image-manifest "$TMP/UbuntuImage.json" --config "$CONFIG" \
    --ubuntu-root-gib 8 --ubuntu-home-gib 8 >/dev/null

python3 - "$DISK" "$TMP/base.img" "$ROOT_START" "$HOME_START" <<'PY'
import os, struct, sys
disk, base, root_start, home_start = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
image = open(base, "rb").read()
with open(disk, "rb") as f:
    f.seek(0); gpt = f.read(34 * 512)
    f.seek(-33 * 512, os.SEEK_END); gpt += f.read(33 * 512)
    f.seek(root_start); root = f.read(len(image) + 4096)
    f.seek(root_start); head = f.read(4096)
    f.seek(root_start + len(image)); tail = f.read(4096)
    f.seek(home_start); home = f.read(4096)
assert gpt == open(disk + ".gpt", "rb").read(), "reset touched the GPT"
assert head == image[:4096], "root was not rebuilt from the base image"
assert tail == bytes(4096), "root beyond the base image still carries old data"
assert home == (b"HOME-DATA" * 512)[:4096], "reset touched the home partition"
raw = open(disk + ".config", "rb").read()
assert raw[:8] == b"MUNNAOS1", "no fresh config disk"
n = struct.unpack(">I", raw[8:12])[0]
assert b'"munnaos"' in raw[12:12 + n], "config disk misses the user"
PY

# A running VM holds the disk: the reset must refuse instead of corrupting it.
python3 - "$DISK" <<'PY' &
import fcntl, sys, time
f = open(sys.argv[1], "rb+")
fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
print("locked", flush=True)
time.sleep(20)
PY
holder=$!
sleep 1
if "$VM" --reset-ubuntu "$DISK" --image-manifest "$TMP/UbuntuImage.json" --config "$CONFIG" \
    --ubuntu-root-gib 8 --ubuntu-home-gib 8 >"$TMP/locked.log" 2>&1; then
    echo "reset: FAIL (reset while the disk is locked)"; kill "$holder" 2>/dev/null || true; exit 1
fi
grep -qi "in use" "$TMP/locked.log" || { echo "reset: FAIL (no in-use message)"; cat "$TMP/locked.log"; exit 1; }
kill "$holder" 2>/dev/null || true
wait "$holder" 2>/dev/null || true
echo "reset: fast path ok"

# --- SLOW=1: install, reset, and prove /home survived ---------------------------------
if [[ ${SLOW:-0} == 1 ]]; then
    trap 'echo "reset: FAIL at line $LINENO: $BASH_COMMAND"' ERR
    BASE_IMG=${BASE_IMG:-work/out/munnaos-base.img}
    KERNEL=${KERNEL:-work/out/Image}
    INITRD=${INITRD:-work/out/initramfs.cpio.gz}
    ZST=${ZST:-work/out/munnaos-base.img.zst}
    for f in "$BASE_IMG" "$KERNEL" "$INITRD" "$ZST"; do [[ -e $f ]] || { echo "missing $f"; exit 1; }; done
    ZST="$(cd "$(dirname "$ZST")" && pwd)/$(basename "$ZST")"
    SLOW_DISK="$TMP/slow.img"
    LOG="$TMP/log1"
    LOG2="$TMP/log2"
    LOG3="$TMP/log3"
    LOG4="$TMP/log4"
    sha=$(shasum -a 256 "$ZST" | cut -d' ' -f1)
    bytes=$(wc -c < "$BASE_IMG" | tr -d ' ')
    cat > "$TMP/slow.json" <<JSON
{"release":"26.04.1","url":"file://$ZST","sha256":"$sha","bytes":$bytes}
JSON

    started=$SECONDS
    "$VM" --install-ubuntu "$SLOW_DISK" --image-manifest "$TMP/slow.json" --config "$CONFIG" \
        --ubuntu-root-gib 32 --ubuntu-home-gib 32 >/dev/null

    start() { # log, port, config?
        if [[ -e $SLOW_DISK.config ]]; then
            "$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$SLOW_DISK" --disk "$SLOW_DISK.config:ro" \
                --headless --ssh-port "$2" --log "$1" \
                --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
        else
            "$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$SLOW_DISK" \
                --headless --ssh-port "$2" --log "$1" \
                --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw" >/dev/null 2>&1 &
        fi
        echo $!
    }
    wait_for() { # log, pattern, seconds
        for _ in $(seq 1 "$3"); do
            grep -aq "$2" "$1" 2>/dev/null && return 0
            sleep 1
        done
        return 1
    }
    stop() { kill "$1" 2>/dev/null || true; sleep 3; pkill -f "host/bin/gvproxy" 2>/dev/null || true; }

    pid=$(start "$LOG" 4105)
    trap 'kill "$pid" 2>/dev/null || true; rm -rf "$TMP"' EXIT
    wait_for "$LOG" "munnaos-install: done" 2400 || { echo "reset: FAIL (install timeout)"; exit 1; }
    echo "reset: first install done"
    stop "$pid"
    rm -f "$SLOW_DISK.config"

    pid=$(start "$LOG2" 4106)
    trap 'kill "$pid" 2>/dev/null || true; rm -rf "$TMP"' EXIT
    wait_for "$LOG2" "gdm-greeter" 600 || { echo "reset: FAIL (no GDM after install)"; exit 1; }
    echo "reset: GDM after install"
    stop "$pid"

    # /home survival is proven on the host: the guest's ext4, read with debugfs. The base image
    # has no sshd (the inherited --ssh-port has nothing to forward to), so no guest probe.
    debugfs=${DEBUGFS:-}
    if [[ -z $debugfs ]]; then
        for c in /opt/homebrew/opt/e2fsprogs/sbin/debugfs "$(command -v debugfs || true)"; do
            [[ -x $c ]] && debugfs=$c && break
        done
    fi
    [[ -n $debugfs ]] || { echo "reset: FAIL (debugfs not found; brew install e2fsprogs)"; exit 1; }
    home_copy() { # output file: the 32 GiB home partition at 1 MiB + 32 GiB
        dd if="$SLOW_DISK" of="$1" bs=1048576 skip=$((1 + 32 * 1024)) count=$((32 * 1024)) conv=sparse 2>/dev/null
    }
    home_stat() {
        "$debugfs" -R 'stat /munnaos/.bashrc' "$1" 2>/dev/null | grep -E '^\s*(Inode:|ctime:|mtime:|crtime:)|Size:'
    }
    home_copy "$TMP/home-before.img"
    before=$(home_stat "$TMP/home-before.img") || true
    if [[ $before != *"Inode:"* ]]; then
        echo "reset: FAIL (no .bashrc in the extracted home)"
        "$debugfs" -R 'ls -l /' "$TMP/home-before.img" 2>&1 | head -10
        exit 1
    fi
    echo "reset: home before the reset ok"
    marker_before=$("$debugfs" -R 'cat /munnaos/reset-marker' "$TMP/home-before.img" 2>/dev/null | tr -d '\r\n')
    [[ $marker_before == "m3-reset-marker" ]] || { echo "reset: FAIL (the guest did not write its marker)"; exit 1; }

    if ! "$VM" --reset-ubuntu "$SLOW_DISK" --image-manifest "$TMP/slow.json" --config "$CONFIG" \
        --ubuntu-root-gib 32 --ubuntu-home-gib 32 >"$TMP/reset.log" 2>&1; then
        echo "reset: FAIL (reset command)"; tail -5 "$TMP/reset.log"; exit 1
    fi
    echo "reset: root rebuilt"
    [[ -e $SLOW_DISK.config ]] || { echo "reset: FAIL (no config disk after reset)"; exit 1; }

    # The reset boot reinstalls the system and reboots into GDM; the user's marker must survive.
    pid=$(start "$LOG3" 4107)
    trap 'kill "$pid" 2>/dev/null || true; rm -rf "$TMP"' EXIT
    wait_for "$LOG3" "munnaos-install: done" 2400 || { echo "reset: FAIL (reset install timeout)"; exit 1; }
    echo "reset: reinstall done"
    stop "$pid"
    rm -f "$SLOW_DISK.config"

    pid=$(start "$LOG4" 4108)
    trap 'kill "$pid" 2>/dev/null || true; rm -rf "$TMP"' EXIT
    wait_for "$LOG4" "gdm-greeter" 600 || { echo "reset: FAIL (no GDM after reset)"; tail -20 "$LOG4"; exit 1; }
    echo "reset: GDM after reset"
    stop "$pid"
    home_copy "$TMP/home-after.img"
    after=$(home_stat "$TMP/home-after.img")
    marker_after=$("$debugfs" -R 'cat /munnaos/reset-marker' "$TMP/home-after.img" 2>/dev/null | tr -d '\r\n')
    [[ $marker_after == "m3-reset-marker" ]] || { echo "reset: FAIL (no marker after the reset)"; exit 1; }
    if [[ $after != "$before" ]]; then
        echo "reset: FAIL (/home was recreated: .bashrc stat changed)"
        diff <(echo "$before") <(echo "$after") | head -10
        exit 1
    fi
    echo "reset: SLOW PASS (install + reset + GDM in $((SECONDS - started))s, /home kept: .bashrc stat unchanged)"
fi
