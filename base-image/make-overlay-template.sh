#!/usr/bin/env bash
# Creates a tiny pre-formatted ext4 file used as the starting overlay disk.
# The app clones it and extends it to the size limit; the guest runs resize2fs at boot.
set -euo pipefail
OUT="${OUT:-out/overlay-template.img}"
SIZE="${SIZE:-256M}"
command -v mkfs.ext4 >/dev/null 2>&1 || { echo "mkfs.ext4 not found (install e2fsprogs)" >&2; exit 1; }
mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
truncate -s "$SIZE" "$OUT"
mkfs.ext4 -F -L munna-overlay -m 0 "$OUT" >/dev/null
echo "Overlay template ready: $OUT ($(du -h "$OUT" | cut -f1) on disk, $SIZE logical)"
