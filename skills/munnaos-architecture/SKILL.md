---
name: MunnaOS Architecture
description: Use when you need to know where code lives in MunnaOS Desktop, how install/boot/reset flow works, the disk or config-disk formats, the host-guest console protocol, or which files are MunnaOS-specific versus inherited engine code.
---

# MunnaOS Desktop — Architecture Map

A macOS app (Swift launcher) that boots a full Ubuntu 26.04 arm64 VM with
libkrun. Forked from `fxgl/steamac`; the engine is kept, SteamOS product paths
are replaced; SteamOS, RAUC, A/B slots and Valve image handling are gone.

## Process model

- One Swift executable: `steamac-vm` (dev: `work/out/steamac-vm`; bundled in
  `work/out/MunnaOS Desktop.app/Contents/MacOS/`). It is both the app UI
  (`main.swift` → `Supervisor`) and the VM host binary.
- `Supervisor` owns the child VM process, the reboot loop, `gvproxy`
  (user-mode networking) and between-boot reset work.
- The child boots the guest with the host-provided kernel (`work/out/Image`),
  initramfs (`work/out/initramfs.cpio.gz`) and disk(s); extra disks appear as
  `vdb`, … in order.

## Repo map

| Path | What it is |
|---|---|
| `host/launcher/Sources/steamac-vm/` | Swift launcher (engine + MunnaOS additions) |
| `host/launcher/build.sh` | Builds `work/out/steamac-vm` + app bundle, syncs `Localizable.xcstrings` |
| `host/launcher/bundle.sh` | Assembles `work/out/MunnaOS Desktop.app`; checks guest receipts |
| `host/launcher/dist.sh` | Signed/notarized DMG (`work/out/dist/`); `--no-notarize` for local |
| `host/launcher/Resources/UbuntuImage.json` | The pinned base-image manifest |
| `host/launcher/Sources/CZstd/` | Bundled zstd; `czstd_stream_feed` streams frames |
| `guest/integration/` | Files copied into the base image (units, scripts, fstab, netplan, GDM conf) |
| `guest/kernel/`, `guest/mesa/` | Guest kernel build and patched Mesa/Venus ICD |
| `scripts/build-image.sh` | Guest image steps (docker): `builder base desktop initramfs` |
| `scripts/steps/10-ubuntu-base.sh` | Builds the 4 GiB sparse base rootfs + integration files |
| `scripts/steps/11-ubuntu-desktop.sh` | Dev desktop flavour (`ubuntu-desktop-minimal`, GDM) |
| `scripts/steps/20-initramfs.sh` | Initramfs (mount, grow root, switch_root, recovery shell) |
| `scripts/release-image.sh` | zstd-compress base, write `UbuntuImage.json`, `MUNNAOS_PIN=1` updates the pin |
| `scripts/config.env` | Every pinned external input (Ubuntu tarball, snapshot, sizes) |
| `scripts/use-today.sh` | Prepare a dev disk and open the app (munnaos/munnaos) |
| `scripts/run-ubuntu.sh` | Console/desktop/reset dev VM runner (`--desktop`, `--reset`) |
| `tests/`, `scripts/test/` | Gates (`branding`, `ubuntu-image`, `ubuntu-*`; see `munnaos-test`) |
| `.github/workflows/base-image.yml` | CI: builds base, pins manifest, attaches assets to `m*` tags |
| `docs/superpowers/{specs,plans}/` | Approved design and per-milestone plans |
| `manual/`, `README.md` | User/build docs |
| `work/out/` | All build outputs (gitignored) |

Inherited-but-unused engine directories (`host/dxmt`, `host/shader-store`,
`host/vrhost`, `wmtr`, `services`, streaming/game-profile Swift files) are kept
by decision; hide surfaces rather than delete engine code.

## MunnaOS-specific Swift files

- `UbuntuImage.swift` — manifest load/validate, resumable download, SHA256,
  sparse write, streaming decompress helper.
- `UbuntuDisk.swift` — GPT create (`create`) and `resetRoot` (rebuild root only).
- `UbuntuConfigDisk.swift` — `MUNNAOS1` config disk encode/decode/write.
- `UbuntuInstall.swift` — shared prepare core + `--install-ubuntu` CLI.
- `UbuntuReset.swift` — reset queue/pending/apply + `--reset-ubuntu` CLI.
- `InstallWindow.swift` — in-app installer UI/model (`InstallerModel`, phases).
- `ResetWindow.swift` — reset prompt (`ResetPrompt`).
- `UbuntuFirstBootCheck.swift` — selftest for first-boot failure/network paths.

Engine files you will likely read: `main.swift`, `Supervisor.swift`,
`Options.swift`, `Settings.swift`, `SettingsWindow.swift`, `Progress.swift`,
`AppBundle.swift`, `GPT.swift`, `DiskLock.swift`, `DiskGrower.swift`,
`DiskShrinker.swift`.

## Download → disk → first boot

1. No disk at launch (`o.needsDisk`) → `InstallerWindowController` → user fills
   user/password/hostname/timezone/keymap/locale, disk path, home size (root is
   32 GiB).
2. `UbuntuInstall.prepare`:
   - download `manifest.url` → `<disk>.zst.part` (HTTP `Range` resume);
   - verify SHA256 of the `.part`, then move to `<disk>.zst`;
   - decompress streamingly into `<disk>.installing` (skip zero blocks → sparse);
   - create GPT + filesystems on the staged disk, write primary GPT last;
   - write config disk `<disk>.config` (at least 4096 bytes, mode 0600);
   - move staged files into place; on any failure the `defer` removes them.
3. Boot: supervisor starts `gvproxy` (network) and the VM with
   `--disk <disk> --disk <disk>.config:ro`.
4. Guest: `munnaos-desktop-install.service` runs because `/dev/vdb` exists. It
   reads the config, installs `ubuntu-desktop-minimal` + Mesa/Vulkan tools,
   creates the user in `sudo,adm`, sets hostname/timezone/keymap/locale,
   enables `gdm`, writes `/var/lib/munnaos/desktop-installed`, syncs, reboots.
   The host deletes `<disk>.config` when it sees `munnaos-install: done`.
5. Next boot: GDM. `/var/lib/munnaos/desktop-installed` keeps the installer
   unit inactive.

## Reset (keep files)

`Settings → Advanced → Reset System (keep files)…` (or `--reset-ubuntu`) queues
`reset.disk` (via `UbuntuReset.queue`, padded `UbuntuConfigDisk.write`); the
supervisor applies it while the VM is stopped, before the next boot:

- `DiskLock` exclusive `flock` on the disk;
- validate the exact two-partition GPT layout (`root`, `home`) and LBAs;
- stream the base image into the `root` partition from `<disk>.zst` (re-download
  if missing), `F_PUNCHHOLE` the trailing root bytes (zero-fill fallback);
- leave GPT headers, PARTUUIDs and `home` untouched; write a fresh config disk;
- boot once more to reinstall the desktop into the fresh root.

## Disk layout

- GPT: partition 1 `root` (LABEL `munnaos-root`, ext4, 32 GiB), partition 2
  `home` (LABEL `home`, ext4, growable; installer default 64 GiB).
- `guest/integration/etc/fstab` mounts `LABEL=munnaos-root /` and `LABEL=home
  /home`; on the home partition the user dir is the partition root (so
  `debugfs` sees `/munnaos/.bashrc`, not `/home/munnaos/.bashrc`).
- Sparse APFS file; disk growth/compaction are inherited engine features.

## Config disk format

Raw disk on `/dev/vdb`:

```
offset 0   : ASCII magic "MUNNAOS1" (8 bytes)
offset 8   : big-endian UInt32 JSON length
offset 12  : JSON (keys: user, password, hostname, timezone, keymap, locale,
             optional test_marker)
total      : padded with zeros to at least 4096 bytes; file mode 0600
```

The guest other than the installer ignores it; `munnaos-firstboot` exits early
when `/dev/vdb` is present. The host deletes it after a successful install.

## Host ↔ guest console protocol

The guest installer prints to `/dev/console`:

```
munnaos-install: <pct> <text>     e.g. "munnaos-install: 30 Installing desktop (412 packages)"
munnaos-install: done
munnaos-install: failed <reason>
```

`BootProgress.consoleLine` and `InstallerModel.consoleLine` parse these:
`<pct>` updates progress, `done` moves to "Starting the desktop…", `failed`
sets stage `boot-failed` / `InstallerModel.phase = .failed(...)` and must never
be followed by an `onReady`. `Multi-User System` / `munnaos login:` mark a normal
console boot ready, but not after a failed install.

## Host-only selftests

`--selftest-ubuntu-image`, `--selftest-ubuntu-config`, `--selftest-ubuntu-disk`,
`--selftest-settings` (see `munnaos-test`). UI screenshot selftests write to
`--selftest-out DIR` (use `mktemp -d`; never the current directory).
