# 04 — Base image pipeline (GitHub)

## Build
- Script: `base-image/build-ubuntu-arm64.sh`. Must run as root on **Linux ARM64** (debootstrap, loop devices, mkfs). The GitHub Actions workflow uses the GitHub-hosted `ubuntu-24.04-arm` runner label (confirm it is available for the chosen repo, especially if private).
- Image layout: GPT, partition 1 = EFI System Partition (FAT32, 512 MB), partition 2 = ext4 root labelled `munna-root`.
- Contents: Ubuntu 24.04 (noble) arm64, `linux-image-generic`, `grub-efi-arm64`, a lightweight-but-complete desktop (start with `ubuntu-desktop-minimal`; consider XFCE or KDE if too heavy), `overlayroot`, `spice-vdagent`, `openssh-client`, virtiofs mount unit for `macshare`, resize unit for the overlay disk.
- Output: `ubuntu-24.04-arm64-desktop.img` -> gzip -> split into parts <= 1900 MB.
- `make_manifest.py OUT_DIR IMAGE OVERLAY_TEMPLATE OWNER/REPO TAG ID` creates the release files. `base-image/test_make_manifest.py` runs unit tests for it (also run by `scripts/verify.sh`).

## Release assets
```
ubuntu-24.04-arm64-desktop-<date>.img.gz.part-aa, -ab, ...
overlay-template.img.gz
manifest.json
SHA256SUMS
```
Part suffixes are `-aa` through `-zz` (676 parts maximum). The exact filenames come from the `id` passed to `make_manifest.py`; URLs in `manifest.json` point at `https://github.com/arafsk/MunnaOS-Desktop/releases/download/TAG/<file>`.

## manifest.json schema (the app and the build script must agree)
```json
{
  "id": "ubuntu-24.04-arm64-desktop-20261220",
  "distro": "ubuntu",
  "version": "24.04",
  "arch": "arm64",
  "compression": "gzip",
  "parts": [ { "url": "https://github.com/arafsk/MunnaOS-Desktop/releases/download/TAG/FILE", "sha256": "...", "size": 1900000000 } ],
  "imageSha256": "sha256 of the decompressed .img",
  "imageSize": 12884901888,
  "overlayDevice": "/dev/vdb",
  "overlayTemplate": { "url": "...", "sha256": "...", "size": 1234567 }
}
```
(`BaseImageManifest` in `Sources/MunnaCore/Manifest.swift` implements this. If you change one, change the other and the tests.)

## Trademark / licence notes
Ubuntu, Fedora and Arch have trademark and redistribution rules. Before publishing an image publicly, check each project's current policy; if unsure, publish a build *script* and let users build it, or use clearly-distinct naming. Record the result in DECISIONS.md.
