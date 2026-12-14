#!/usr/bin/env bash
# Compress the base image and write the manifest the app pins.
#   MUNNAOS_IMAGE_URL overrides the release asset URL.
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=${1:-work/out/munnaos-base.img}
ZST=${2:-work/out/munnaos-base.img.zst}
[[ -f $IMG ]] || { echo "missing $IMG" >&2; exit 1; }
URL=${MUNNAOS_IMAGE_URL:-https://github.com/arafsk/MunnaOS-Desktop/releases/download/m3/$(basename "$ZST")}
zstd -19 -T0 -f "$IMG" -o "$ZST"
sha=$(shasum -a 256 "$ZST" | cut -d' ' -f1)
bytes=$(wc -c < "$IMG" | tr -d ' ')
cat > work/out/UbuntuImage.json <<JSON
{"release":"26.04.1","url":"$URL","sha256":"$sha","bytes":$bytes}
JSON
echo "image: $ZST (sha256 $sha, logical $bytes bytes)"
echo "manifest: work/out/UbuntuImage.json"
