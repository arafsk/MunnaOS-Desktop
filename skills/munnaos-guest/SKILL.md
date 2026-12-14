---
name: MunnaOS Guest
description: Use when changing first boot, the guest installer, systemd units, the config disk reader, fstab, networking, kernel cmdline, initramfs, or anything baked into the Ubuntu base image under guest/ or scripts/steps/.
---

# MunnaOS Desktop — Guest Integration

Everything the Ubuntu guest needs beyond a stock 26.04 rootfs lives in
`guest/integration/` and is copied into the base image by
`scripts/steps/10-ubuntu-base.sh`.

## Layout

```
guest/integration/
  usr/local/sbin/munnaos-desktop-install   # first-boot desktop installer (gated on /dev/vdb)
  usr/local/sbin/munnaos-firstboot         # creates default user when no config disk (dev/console path)
  usr/local/sbin/munnaos-gpu-report        # writes GPU report after GDM
  usr/lib/systemd/user-environment-generators/90-munnaos-gpu
  etc/systemd/system/munnaos-desktop-install.service
  etc/systemd/system/munnaos-firstboot.service
  etc/systemd/system/munnaos-network-check.service
  etc/systemd/system/munnaos-gpu-report.service
  etc/fstab            # LABEL=munnaos-root /, LABEL=home /home
  etc/hostname, etc/hosts
  etc/netplan/50-munnaos.yaml, etc/NetworkManager/conf.d/munnaos.conf
  etc/gdm3/custom.conf
```

Build steps: `scripts/steps/10-ubuntu-base.sh` (base rootfs + integration,
4 GiB sparse `work/out/munnaos-base.img`), `11-ubuntu-desktop.sh` (dev desktop
flavour `work/out/munnaos-desktop.img`), `20-initramfs.sh`
(`work/out/initramfs.cpio.gz`). Pinned inputs are in `scripts/config.env`.
Kernel config comes from `guest/kernel/`.

## Installer contract (`munnaos-desktop-install`)

- Runs once on first boot when `/dev/vdb` exists and
  `/var/lib/munnaos/desktop-installed` does not (`Conditions` on the unit).
- Reads the config disk: magic `MUNNAOS1`, big-endian UInt32 length, JSON
  (`user`, `password`, `hostname`, `timezone`, `keymap`, `locale`, optional
  `test_marker`); config parsed before apt so a malformed config fails fast.
- Rewrites apt sources for the release codename (archive + updates + security).
- `apt-get update` retried 3× with `Acquire::Retries=3
  -o Acquire::http::Timeout=30`; `apt-get install
  ubuntu-desktop-minimal mesa-vulkan-drivers vulkan-tools mesa-utils
  mesa-utils-extra` runs in the background with `--force-confold`, and a loop
  logs package-count progress (`30 + installed*45/1500`, capped 75) every 15 s.
- Creates the user (`useradd -m -s /bin/bash -G sudo,adm`, or `-M` when
  `/home/$user` already exists after a reset), then **unconditionally**
  `usermod -aG sudo,adm` and fails unless `id -nG` contains `sudo`.
- Sets password, hostname, timezone, keymap, locale (best-effort; only useradd /
  usermod / chpasswd abort). Optional `test_marker` is written to
  `/home/$user/reset-marker` (used by the reset slow test).
- Enables `gdm`, removes `/run/munnaos-config.json`, creates
  `/var/lib/munnaos/desktop-installed`, `sync`, logs `done`, reboots.
- Every status line goes to `/dev/console` as
  `munnaos-install: <pct> <text>`; failures are
  `munnaos-install: failed <reason>` and exit 1. The host UI treats `failed`
  as a visible failure and must never report ready after it.

## First boot without a config disk

`munnaos-firstboot` exits immediately if `/dev/vdb` is present (the installer
owns user creation). Otherwise it creates `munnaos`/`munnaos` in `sudo,adm`,
sets hostname, enables `gdm`, writes `/var/lib/munnaos/firstboot-done`. This
keeps the console/desktop tests fast.

## Progress / readiness

- `munnaos-network-check.service` prints `munnaos: network up` when an IPv4
  global address appears (the boot test waits for it).
- `BootProgress` / `InstallerModel` parse `munnaos-install:` lines; `done`
  moves to "Starting the desktop…" and GDM hides the overlay.
- Host-side networking is `gvproxy`; the supervisor must start it even when
  `Options.needsDisk` is true (first-run installer boots a VM that needs
  network). Serial console is `hvc0`; default cmdline
  `console=hvc0 loglevel=4 rootwait`.

## Changing guest files

1. Edit under `guest/integration/` or `scripts/steps/` (keep scripts POSIX `/bin/sh`
   where the existing ones are; `set -eu`).
2. Syntax-check: `sh -n guest/integration/usr/local/sbin/munnaos-desktop-install`.
3. Rebuild the base image (Docker/OrbStack running):
   `./scripts/build-image.sh builder base`.
4. Rebuild the launcher/bundle: `host/launcher/build.sh` (receipts check).
5. Run `bash tests/branding.sh` and `bash tests/ubuntu-image.sh` (the latter
   greps the shipped installer for `sudo,adm` and `Acquire::Retries=3`).
6. Run the covering slow gate:
   - `munnaos-desktop-install`, firstboot, config disk, apt, user creation:
     `SLOW=1 bash scripts/test/ubuntu-install.sh`
   - reset / `UbuntuDisk.resetRoot` / root-image streaming:
     `SLOW=1 bash scripts/test/ubuntu-reset.sh` (it also reinstalls the desktop)
   - both areas touched (e.g. base image or installer *and* reset):
     run both.
   `SLOW=1 bash scripts/test/ubuntu-install-cli.sh` is a faster boot check of the
   CLI prepare path; it does not replace the gates above.
7. Generate a local manifest with `./scripts/release-image.sh` if you need
   `--install-ubuntu` or the dev binary's in-app installer against the fresh
   base; never commit a locally re-pinned `host/launcher/Resources/UbuntuImage.json`.

## Gotchas

- A config disk smaller than 4096 bytes is silently not attached by the kernel;
  `UbuntuConfigDisk.write` pads to 4096 and chmods 0600.
- Home partition user dir is the partition root (`/munnaos/.bashrc` in
  `debugfs`), not `/home/munnaos`.
- Changing the base image changes the compressed asset hash; the committed pin
  belongs to CI's build (see `munnaos-release`).
- Snap/kernel requirements are checked by `scripts/test/kernel-config.sh`; don't
  drop those configs when touching the kernel.
- `tests/ubuntu-image.sh` asserts the installer contents; update it when the
  contract changes rather than bending the installer to old assertions.
