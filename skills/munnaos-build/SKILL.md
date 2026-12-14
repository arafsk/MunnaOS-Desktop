---
name: MunnaOS Build
description: Use when building the launcher, app bundle, kernel, initramfs, base or desktop image, or when a build fails because of Xcode, Docker/OrbStack, missing headers, stale receipts, or shadowed host tools.
---

# MunnaOS Desktop — Build

## Quick reference

```sh
# Everything (guest then host): kernel, Mesa fetch, base image, initramfs; MoltenVK,
# KosmicKrisp (macOS 26+ only), libepoxy, virglrenderer, libkrun, launcher + app bundle.
./build.sh

./build.sh host          # macOS side only
./build.sh guest         # guest side only

# Individual pieces
guest/kernel/build.sh                                  # work/out/Image
./scripts/build-image.sh builder base initramfs        # base image + initramfs
./scripts/build-image.sh desktop                       # 16 GiB dev desktop flavour (GDM)
host/launcher/build.sh                                 # work/out/steamac-vm + app bundle
host/launcher/bundle.sh                                # re-assemble the .app only
host/launcher/dist.sh [--no-notarize]                  # signed DMG (see munnaos-release)
```

`host/launcher/build.sh` is usually all you need after Swift edits.
`Xcode 26+` is required for `actool` (app icon). If Xcode is not selected
system-wide, prefix commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

## What changed → what to rebuild

| You changed | Rebuild |
|---|---|
| `host/launcher/Sources/**` (Swift, CZstd) | `host/launcher/build.sh` |
| `host/launcher/Localizable.xcstrings`, UI strings | `host/launcher/build.sh` (runs `l10n.py` sync) |
| `guest/integration/**`, `scripts/steps/**`, `scripts/config.env` | `./scripts/build-image.sh builder base` then `host/launcher/build.sh` |
| `guest/kernel/**` | `guest/kernel/build.sh` then bundle |
| `guest/mesa/**` | `./guest/mesa/build.sh fetch aarch64` then `./scripts/build-image.sh builder base` |
| `guest/initramfs/**` | `./scripts/build-image.sh initramfs` |
| `host/libkrun/**`, `virglrenderer`, `libepoxy` | the matching `host/*/build.sh` then launcher |

**Pin caveat:** rebuilding `work/out/munnaos-base.img` changes its bytes, so the
committed pin (`host/launcher/Resources/UbuntuImage.json`, hashed from CI's
compressed asset) will no longer match a local rebuild — that is expected.
`bash scripts/test/ubuntu-manifest.sh` (local mode) will fail after a rebuild
until you regenerate the local manifest with `./scripts/release-image.sh`
(writes `work/out/UbuntuImage.json`, no pin update unless `MUNNAOS_PIN=1`).
**Do not commit a locally re-pinned `UbuntuImage.json`** — see `munnaos-release`.

## Environment requirements

- Apple silicon Mac, macOS 15+, ~150 GB free (sparse disks), Hypervisor.framework
  available (not inside a VM).
- Xcode 26+ full install, Homebrew, rustup.
- OrbStack or Docker with linux/arm64 and `--privileged` containers (guest
  image/kernel builds; start OrbStack first: `open -a OrbStack`, check
  `docker info`).
- Homebrew: `meson ninja pkg-config dtc xz lld sshpass go`; `e2fsprogs`
  (`debugfs`/`mke2fs`) lives at `/opt/homebrew/opt/e2fsprogs/sbin`.
- `zstd` for `scripts/release-image.sh`.

## Build artifacts (all under `work/out/`, gitignored)

- `steamac-vm` — dev binary; `MunnaOS Desktop.app` — bundle.
- `Image`, `initramfs.cpio.gz` — guest kernel and initramfs.
- `munnaos-base.img` — 4 GiB sparse base rootfs.
- `munnaos-base-26.04.img.zst` (+ `.sha256`), `UbuntuImage.json` — release asset + local manifest.
- `munnaos-desktop.img` — dev desktop flavour used by `scripts/use-today.sh` / `run-ubuntu.sh --desktop`.
- `host/bin/gvproxy`, `host/lib/libkrun*.dylib` — runtime deps.

## Failure playbook

- `actool not found` → install Xcode 26+, `sudo xcode-select -s /Applications/Xcode.app`
  or set `DEVELOPER_DIR`.
- `missing work/out/host/include/libkrun.h` → build `host/libkrun/build.sh`
  (or `./build.sh host` partly) first.
- `bundle.sh` refuses stale/missing receipts → the guest artifact inputs changed;
  rerun the named step (`guest/kernel/build.sh`, `scripts/build-image.sh …`) so the
  receipt matches, then rebuild the launcher.
- Docker errors (`Cannot connect to the Docker daemon`, exec format) → start
  OrbStack; the container is `--platform linux/arm64`.
- `release-image.sh` failing on `stat` → this host has GNU `stat` shadowing BSD;
  the script already uses `wc -c`. Don't reintroduce `stat -f%z`.
- `debugfs: command not found` in tests → `export PATH=/opt/homebrew/opt/e2fsprogs/sbin:$PATH`.
- Guest build runs in containers and can take several minutes; desktop flavour
  downloads ~1.5 GB of packages. Don't kill a slow build prematurely.
- `--selftest-settings` or `--help` mismatches after a rebuild: confirm you are
  running `work/out/steamac-vm` (the freshly built binary), not an older copy.

## What to run after a build

`bash tests/branding.sh` (fast), and the matching gate from `munnaos-test`.
For a usable dev environment: `./scripts/use-today.sh` prepares a disk at
`~/Library/Application Support/com.arafsk.munnaos/munnaos.img` from the desktop
flavour and opens the app (login `munnaos` / `munnaos`).
