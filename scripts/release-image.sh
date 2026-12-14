#!/usr/bin/env bash
# Compress the base image and write the manifest the app pins.
#   MUNNAOS_IMAGE_URL    overrides the release asset URL
#   MUNNAOS_RELEASE_TAG  release tag in the default URL (default: m3)
#   MUNNAOS_PIN=1        also update host/launcher/Resources/UbuntuImage.json
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=${1:-work/out/munnaos-base.img}
ZST=${2:-work/out/munnaos-base-26.04.img.zst}
TAG=${MUNNAOS_RELEASE_TAG:-m3}
[[ -f $IMG ]] || { echo "missing $IMG" >&2; exit 1; }
URL=${MUNNAOS_IMAGE_URL:-https://github.com/arafsk/MunnaOS-Desktop/releases/download/$TAG/$(basename "$ZST")}
mkdir -p "$(dirname "$ZST")"
zstd -19 -T0 -f "$IMG" -o "$ZST"
sha=$(shasum -a 256 "$ZST" | cut -d' ' -f1)
bytes=$(wc -c < "$IMG" | tr -d ' ')
printf '%s  %s\n' "$sha" "$(basename "$ZST")" > "$ZST.sha256"
cat > work/out/UbuntuImage.json <<JSON
{"release":"26.04.1","url":"$URL","sha256":"$sha","bytes":$bytes}
JSON
if [[ ${MUNNAOS_PIN:-0} == 1 ]]; then
    mkdir -p host/launcher/Resources
    cp work/out/UbuntuImage.json host/launcher/Resources/UbuntuImage.json
    echo "pinned: host/launcher/Resources/UbuntuImage.json"
fi
echo "image: $ZST (sha256 $sha, logical $bytes bytes)"
echo "manifest: work/out/UbuntuImage.json"
