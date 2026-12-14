#!/usr/bin/env bash
# The manifest the app pins must describe the base image this tree builds, with the release
# asset's name and hash. Run after scripts/release-image.sh (and MUNNAOS_PIN=1 to update it).
set -euo pipefail
cd "$(dirname "$0")/../.."
MANIFEST=${MANIFEST:-host/launcher/Resources/UbuntuImage.json}
IMG=${BASE_IMG:-work/out/munnaos-base.img}
ZST=${ZST:-work/out/munnaos-base-26.04.img.zst}
release=0
[[ ${1:-} == --release ]] && release=1
[[ -f $MANIFEST ]] || { echo "manifest: missing $MANIFEST"; exit 1; }
if (( release )); then
    # Verify the pin against the published release asset (it was built by CI, not this tree).
    url=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["url"])' "$MANIFEST")
    tmp=$(mktemp "${TMPDIR:-/tmp}/munnaos-manifest.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL --retry 3 "$url" -o "$tmp" || { echo "manifest: cannot download $url"; exit 1; }
    ZST=$tmp
else
    [[ -f $ZST ]] || { echo "manifest: missing $ZST (run scripts/release-image.sh)"; exit 1; }
    [[ -f $IMG ]] || { echo "manifest: missing $IMG"; exit 1; }
fi

python3 - "$MANIFEST" "$ZST" "$IMG" "$([[ $release == 1 ]] && echo release || echo local)" <<'PY'
import hashlib, json, os, re, sys
manifest, zst, img = sys.argv[1:4]
m = json.load(open(manifest))
assert re.fullmatch(r"26\.04\.\d+", m.get("release", "")), "release must be 26.04.x"
assert m.get("url", "").startswith("https://github.com/arafsk/MunnaOS-Desktop/releases/download/"), "release URL"
assert re.fullmatch(r"[0-9a-f]{64}", m.get("sha256", "")), "sha256 must be 64 lowercase hex digits"
h = hashlib.sha256()
with open(zst, "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h.update(chunk)
assert h.hexdigest() == m["sha256"], f"sha256 differs: image {h.hexdigest()}, manifest {m['sha256']}"
if sys.argv[4] != "release":
    assert os.path.getsize(img) == m["bytes"], f"bytes differ: image {os.path.getsize(img)}, manifest {m['bytes']}"
if sys.argv[4] != "release":
    assert m["url"].rsplit("/", 1)[-1] == os.path.basename(zst), "manifest names a different asset"
PY

# The bundle ships exactly this file (bundle.sh copies it); a stale copy is a release bug.
if [[ -d "work/out/MunnaOS Desktop.app" ]]; then
    cmp -s "$MANIFEST" "work/out/MunnaOS Desktop.app/Contents/Resources/UbuntuImage.json" \
        || { echo "manifest: the app bundle's copy differs (rebuild with host/launcher/build.sh)"; exit 1; }
fi
echo "manifest: ok ($MANIFEST)"
