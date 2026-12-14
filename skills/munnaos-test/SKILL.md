---
name: MunnaOS Test
description: Use when choosing which test or gate to run for a MunnaOS Desktop change, when a test fails, before claiming work is done, or when deciding between fast and SLOW gates and known pre-existing failures.
---

# MunnaOS Desktop — Tests and Gates

Run from the repo root. Tests assume a built tree (`work/out/steamac-vm`,
images) — see `munnaos-build`.

## Fast suite (minutes, no desktop install)

```sh
bash tests/branding.sh                 # identity + no Steam remnants; scans UI files for Steam/SteamOS/DXMT
bash tests/ubuntu-image.sh             # base image contents: pinned release, integration files, installer has sudo/adm + apt retries
bash tests/ubuntu-desktop-image.sh     # dev desktop flavour ships ICD + Vulkan tools
bash scripts/test/kernel-config.sh     # Ubuntu/snap kernel requirements
bash scripts/test/ubuntu-boot.sh       # boots the base image to a login prompt (VM)
bash scripts/test/ubuntu-install-cli.sh   # CLI prepare path only (disk + config), no boot
bash scripts/test/ubuntu-reset.sh      # fast reset: GPT/home untouched, root rebuilt, lock honoured
bash scripts/test/ubuntu-installer-ui.sh  # 5 installer states render + no Steam words; reports known selftest failures
bash scripts/test/ubuntu-manifest.sh   # local manifest checks (expects fresh release-image.sh output)
bash scripts/test/ubuntu-manifest.sh --release   # downloads the published release asset and checks the pinned SHA
```

Desktop-flavour gates (need `./scripts/build-image.sh desktop`):

```sh
bash scripts/test/ubuntu-gdm.sh        # desktop flavour reaches GDM/GNOME
bash scripts/test/ubuntu-venus.sh      # Virtio Venus device + zink in the greeter
```

Binary selftests (fast, no boot):

```sh
./work/out/steamac-vm --selftest-ubuntu-image
./work/out/steamac-vm --selftest-ubuntu-config
./work/out/steamac-vm --selftest-ubuntu-disk
./work/out/steamac-vm --selftest-settings --selftest-out "$(mktemp -d)"   # includes UbuntuFirstBootSelfCheck
```

`--selftest-settings` includes `UbuntuFirstBootSelfCheck` (failed install is a
failed stage, never ready; installer window shows failure; supervisor starts
gvproxy for the first run). Always pass a fresh `--selftest-out` directory.

## Slow gates (15–30 minutes, need network and a VM)

```sh
SLOW=1 bash scripts/test/ubuntu-install-cli.sh   # CLI install + full first boot to GDM
SLOW=1 bash scripts/test/ubuntu-install.sh       # guest installer: first boot installs desktop, reboots, GDM; asserts user in sudo + apt progress
SLOW=1 bash scripts/test/ubuntu-reset.sh         # install, reset, reinstall, GDM; proves /home unchanged via debugfs
bash scripts/test/ubuntu-boot-negative.sh        # junk root must land in recovery shell, not hang
```

Which slow gate covers which change:

- Installer / firstboot / config disk / apt / user creation →
  `SLOW=1 bash scripts/test/ubuntu-install.sh`
- Reset / `resetRoot` / root-image streaming →
  `SLOW=1 bash scripts/test/ubuntu-reset.sh`
- Base image, initramfs, kernel, or both areas → run both.
- `SLOW=1 bash scripts/test/ubuntu-install-cli.sh` is an optional boot check of
  the CLI path, not a replacement for the above.

Run slow gates when you touch those areas and before a milestone tag. They take
~20–30 minutes each; start them in the background and do non-overlapping work
meanwhile.

## What each gate proves

| Gate | Proves |
|---|---|
| `branding.sh` | MunnaOS identity, no Steam/Valve product code/keys/telemetry; UI strings free of Steam/SteamOS/DXMT (`Steam Controller` allowed) |
| `tests/ubuntu-image.sh` | Base image has pinned Ubuntu release, integration units/scripts, installer adds `sudo,adm` and uses apt retries |
| `ubuntu-install.sh` | Guest first-boot installer works end to end: config disk → apt → user → GDM after reboot |
| `ubuntu-install-cli.sh` | `--install-ubuntu` writes a valid disk + config (fast); full boot with `SLOW=1` |
| `ubuntu-reset.sh` | Reset rebuilds root, keeps GPT/PARTUUID/home, refuses a locked disk (fast); full install+reset+GDM with `/home` stat proof (`SLOW=1`) |
| `ubuntu-manifest.sh` | Pin matches the described image: local build without `--release`; published GitHub asset with `--release` |
| `ubuntu-installer-ui.sh` | Installer screens render non-blank; copy has no Steam words |
| `ubuntu-boot.sh` | Kernel + initramfs + base rootfs reach a login prompt; network comes up |

## Known pre-existing failures (not yours)

- `--selftest-settings` fails 5 `disk shrink` checks (`shrunk GPT still
  selectable`, crash at complete-backup/truncate/primary, clear-half). This
  reproduces on the `m2` tag. `ubuntu-installer-ui.sh` reports them and still
  passes.
- The display-presets check in `--selftest-settings` is intermittent.
- Inherited `--ssh-port` does nothing (the base image has no `sshd`; tests do not
  use SSH).
- The base-image contents gate is `tests/ubuntu-image.sh`; download/verify/
  sparse-write is the binary selftest `--selftest-ubuntu-image` (there is no
  `scripts/test/ubuntu-image.sh`).

## Test hygiene

- Kill stray proxies between VM runs: `pkill -f "host/bin/gvproxy"`.
- One VM per disk: reset takes an exclusive `flock` on the disk; a running VM
  holding the disk makes reset refuse (the test asserts this).
- Use `mktemp -d` for scratch disks/logs (`SLOW` tests log to stdout; capture to
  a `/tmp/*.log` if running in background).
- Fast tests must not be skipped because a slow one passed; both are needed.
- A bug fix needs a check that fails before the fix (selftest in
  `SettingsSelfTest.swift` and/or a shell assertion), then passes after.
- Before claiming done: run the covering fast gates + `tests/branding.sh`; for
  guest/reset changes also run the matching `SLOW=1` gate and report wall time.
