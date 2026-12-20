#!/usr/bin/env python3
"""Compress + split the base image and write manifest.json and SHA256SUMS.

Usage: make_manifest.py OUT_DIR IMAGE OVERLAY_TEMPLATE OWNER/REPO TAG ID

Schema: docs/04-BASE-IMAGE-PIPELINE.md
The part size can be overridden with the PART_BYTES environment variable
(mainly used by the unit tests).
"""
import gzip
import hashlib
import json
import os
import re
import shutil
import sys

PART = int(os.environ.get("PART_BYTES", 1900 * 1024 * 1024))
CHUNK = 4 << 20
ID_RE = re.compile(r"^[A-Za-z0-9._-]+$")
REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(CHUNK), b""):
            h.update(chunk)
    return h.hexdigest()


def gzip_file(src, dst, compresslevel=6):
    """Gzip src -> dst with a deterministic header (no filename/mtime)."""
    with open(src, "rb") as src_f, open(dst, "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw,
                           compresslevel=compresslevel, mtime=0) as gz:
            shutil.copyfileobj(src_f, gz, CHUNK)


def part_name(image_id, index):
    if index < 0 or index >= 26 * 26:
        raise ValueError("too many parts (maximum 676)")
    return f"{image_id}.img.gz.part-{chr(97 + index // 26)}{chr(97 + index % 26)}"


def build(out, image, template, repo, tag, image_id,
          part_size=None, distro="ubuntu", version="24.04",
          arch="arm64", overlay_device="/dev/vdb"):
    part_size = PART if part_size is None else int(part_size)
    if part_size <= 0:
        raise ValueError("part size must be positive")
    if not ID_RE.match(image_id or ""):
        raise ValueError(f"invalid image id: {image_id!r}")
    if not REPO_RE.match(repo or ""):
        raise ValueError(f"invalid owner/repo: {repo!r} (expected OWNER/REPO)")
    if not tag:
        raise ValueError("tag must not be empty")
    if not os.path.isfile(image) or os.path.getsize(image) == 0:
        raise ValueError(f"image is missing or empty: {image}")
    if not os.path.isfile(template) or os.path.getsize(template) == 0:
        raise ValueError(f"overlay template is missing or empty: {template}")

    os.makedirs(out, exist_ok=True)
    base_url = f"https://github.com/{repo}/releases/download/{tag}"

    image_sha = sha256_file(image)
    image_size = os.path.getsize(image)

    # Remove stale parts from an earlier run of the same image id.
    prefix = f"{image_id}.img.gz.part-"
    for name in os.listdir(out):
        if name.startswith(prefix):
            os.remove(os.path.join(out, name))

    gz = os.path.join(out, f".{image_id}.img.gz.tmp")
    try:
        gzip_file(image, gz, compresslevel=6)

        parts = []
        with open(gz, "rb") as f:
            idx = 0
            while True:
                chunk = f.read(part_size)
                if not chunk:
                    break
                name = part_name(image_id, idx)
                path = os.path.join(out, name)
                with open(path, "wb") as p:
                    p.write(chunk)
                parts.append({
                    "url": f"{base_url}/{name}",
                    "sha256": sha256_file(path),
                    "size": len(chunk),
                })
                idx += 1
        if not parts:
            raise ValueError("image compressed to zero bytes")
    finally:
        if os.path.exists(gz):
            os.remove(gz)

    t_name = "overlay-template.img.gz"
    t_path = os.path.join(out, t_name)
    gzip_file(template, t_path, compresslevel=9)

    manifest = {
        "id": image_id,
        "distro": distro,
        "version": version,
        "arch": arch,
        "compression": "gzip",
        "parts": parts,
        "imageSha256": image_sha,
        "imageSize": image_size,
        "overlayDevice": overlay_device,
        "overlayTemplate": {
            "url": f"{base_url}/{t_name}",
            "sha256": sha256_file(t_path),
            "size": os.path.getsize(t_path),
        },
    }
    manifest_path = os.path.join(out, "manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")

    sums_path = os.path.join(out, "SHA256SUMS")
    with open(sums_path, "w", encoding="utf-8") as f:
        for name in sorted(os.listdir(out)):
            if name == "SHA256SUMS" or name.startswith("."):
                continue
            f.write(f"{sha256_file(os.path.join(out, name))}  {name}\n")
    return manifest


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if len(argv) != 6:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    out, image, template, repo, tag, image_id = argv
    manifest = build(out, image, template, repo, tag, image_id,
                     part_size=PART,
                     distro=os.environ.get("DISTRO", "ubuntu"),
                     version=os.environ.get("VERSION", "24.04"),
                     arch=os.environ.get("ARCH", "arm64"),
                     overlay_device=os.environ.get("OVERLAY_DEVICE", "/dev/vdb"))
    print(f"Wrote {len(manifest['parts'])} part(s) and manifest.json to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
