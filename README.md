# MunnaOS Desktop

A macOS app that runs a full Ubuntu LTS desktop in a lightweight virtual machine
on Apple silicon.

> **Status: M3 — install, first boot and reset.** First launch downloads the
> pinned Ubuntu base image, writes a sparse disk and boots; the first boot
> installs the Ubuntu desktop with visible progress. Reset rebuilds the system
> and keeps `/home`. Preview builds are ad-hoc signed (see *Gatekeeper*).

## What works in M3

- **In-app install:** a download from the project's GitHub release, verified
  against the pinned `UbuntuImage.json` (SHA256) before any disk write, then a
  sparse GPT disk (32 GiB root + growable home) and a transient config disk.
- **First boot:** `ubuntu-desktop-minimal` plus the M2 Venus pieces install
  inside the guest with `munnaos-install:` progress in the window; the transient
  config disk (the only place the password lives) is deleted when it finishes.
- **Reset System (keep files):** rebuilds root from the cached base image; the
  GPT, its PARTUUIDs and the whole `home` partition stay untouched.
- **CLI:** `--install-ubuntu` / `--reset-ubuntu` do the same work without a VM.

- Ubuntu 26.04.1 LTS arm64, built from the official base tarball with a pinned
  snapshot package set.
- A sparse GPT disk: 32 GiB ext4 root + growable ext4 home, formatted by the
  guest on first boot.
- Boot through the host-provided kernel and a minimal initramfs
  (mount → grow root → switch_root to systemd) with a recovery shell on failure.
- A dev desktop flavour with `ubuntu-desktop-minimal` reaching GDM.
- **Acceleration (M2):** GNOME on zink over a `Virtio-GPU Venus` device;
  Ubuntu's Mesa stays in place, only the Venus ICD is replaced (Mesa 26.3.0-devel
  + venus-protocol 1.1.3, the host's pair). llvmpipe remains the fallback.
- Window, input, audio, clipboard, shared folder and disk management from the
  engine; SteamOS installation, RAUC, A/B slots and Valve image handling removed.

## Use it today (dev preview)

```sh
./scripts/use-today.sh
```

It prepares a 32 GiB-root / 32 GiB-home disk at
`~/Library/Application Support/com.arafsk.munnaos/munnaos.img` from the desktop
image and opens **MunnaOS Desktop**. Log in as **munnaos / munnaos**.

Requires `work/out/Image`, `work/out/initramfs.cpio.gz`,
`work/out/munnaos-desktop.img` and the app bundle (see *Build and run*).
GNOME runs on Venus when the patched ICD is present and Venus enumerates;
otherwise it falls back to llvmpipe.

## Requirements

- Apple silicon Mac, macOS 15 or newer.
- Xcode 26+ (full installation; `actool` builds the app icon).
- Homebrew, rustup, Docker/OrbStack with arm64 and privileged containers.
- `e2fsprogs` for `debugfs`/`mke2fs` checks (`brew install e2fsprogs`).
- ~150 GB free for a full guest build; disks are sparse.

## Build and run

```sh
./build.sh                        # host stack + guest kernel + Ubuntu base + initramfs
./guest/mesa/build.sh fetch aarch64  # patched Venus ICD for the desktop flavour
./scripts/build-image.sh desktop  # 16 GiB GDM flavour (about 1.5 GB of packages)

./scripts/run-ubuntu.sh           # console VM
./scripts/run-ubuntu.sh --desktop # GDM VM
./scripts/run-ubuntu.sh --reset   # recreate the disk (asks first)
```

The app bundle is assembled at `work/out/MunnaOS Desktop.app` (the base-image
manifest is copied into `Contents/Resources/UbuntuImage.json`). First launch
without a disk opens the in-app installer; **Settings → Advanced → Reset
System (keep files)…** rebuilds Ubuntu while keeping `/home`.

Tests:

```sh
bash tests/branding.sh              # branding/remnant gate
bash tests/ubuntu-image.sh          # base image contents
bash scripts/test/kernel-config.sh  # Ubuntu/snap kernel requirements
bash scripts/test/ubuntu-boot.sh    # boot to a login prompt
bash scripts/test/ubuntu-gdm.sh     # desktop flavour reaches GDM
bash scripts/test/ubuntu-venus.sh   # Virtio Venus device + zink in the greeter
bash tests/ubuntu-desktop-image.sh # desktop image ships the patched ICD
./work/out/steamac-vm --selftest-ubuntu-image   # download/verify/sparse-write selftest
bash scripts/test/ubuntu-install-cli.sh   # CLI install (SLOW=1 for the full boot)
bash scripts/test/ubuntu-installer-ui.sh  # installer screens + branding
bash scripts/test/ubuntu-reset.sh         # reset keeps home (SLOW=1 boots)
bash scripts/test/ubuntu-manifest.sh      # the pinned manifest matches the image
./work/out/steamac-vm --selftest-ubuntu-image   # and -disk, -config, --selftest-settings
```

## Design and plan

- Design: [docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md](docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md)
- M1 plan: [docs/superpowers/plans/2026-12-13-m1-ubuntu-boot.md](docs/superpowers/plans/2026-12-13-m1-ubuntu-boot.md)

## Preview builds and Gatekeeper

Preview builds are ad-hoc signed. On first launch macOS may block the app:
right-click the app → **Open**, or use **System Settings → Privacy & Security →
Open Anyway**. Notarization is deferred until a Developer ID is available.

Crash reporting and report uploads are off (empty Sentry DSN); no automatic
telemetry is sent.

## Based on

[FX Steam Launcher](https://github.com/fxgl/steamac) by FX GAMES FZ LLC,
Apache-2.0. See `LICENSE` and `NOTICE` for the full licence and third-party
attribution.

## Licence

Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
