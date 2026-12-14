---
name: MunnaOS Troubleshoot
description: Use when a VM shows a black screen, no network, a failed or stuck install, a reset problem, a SHA256/download mismatch, a disk lock, a failed build, or any symptom that may have a known cause in MunnaOS Desktop.
---

# MunnaOS Desktop — Troubleshoot

Diagnose with evidence first (logs, selftests, git state), then fix. For any
bug, reproduce it, add a failing check, fix, and re-run the covering gate (see
`munnaos-test`).

## First moves for any VM symptom

```sh
pkill -f "host/bin/gvproxy" 2>/dev/null          # clear a stray proxy from an aborted run
ls -lh ~/Library/Application\ Support/com.arafsk.munnaos/   # disk, <disk>.zst, <disk>.config
./work/out/steamac-vm --help | head -30          # options and current defaults
```

- Run the VM with `--log /tmp/vm.log` to capture the hvc0 console, or headless:
  `./work/out/steamac-vm --kernel work/out/Image --initrd work/out/initramfs.cpio.gz --disk "$D" --headless --log /tmp/vm.log`.
- Selftests are fast and side-effect free:
  `--selftest-ubuntu-image`, `--selftest-ubuntu-config`, `--selftest-ubuntu-disk`,
  `--selftest-settings --selftest-out "$(mktemp -d)"`.

## Symptom → cause → fix

**Installer: `Ubuntu could not be installed: <reason>`**
- Visible failure from a guest `munnaos-install: failed <reason>` line. Causes:
  no network (apt update), mirror error, config disk unreadable (`no config`,
  `config length`, `config user/password`), `useradd`/`usermod`/`chpasswd`.
- Check the host console log for the reason; inside a booted dev VM the guest
  log is `/var/log/munnaos-install.log`.
- Network: the supervisor must run `gvproxy` even on the first run
  (`Supervisor.networkProxyEnabled` must return `network`, not
  `network && !needsDisk`). Confirm `host/bin/gvproxy` exists; `--no-net`
  disables it; no-net VM boot shows no address.
- Retry: quit and relaunch; the installer re-runs from the config disk/disk
  state. A reset (`Reset System (keep files)…`) rebuilds root and retries.

**Installer window stuck at "First boot" or reports ready with a black screen**
- `munnaos-install: failed …` must transition `InstallerModel` to `.failed` and
  `BootProgress` to stage `boot-failed`, suppressing `onReady` on later
  `Multi-User System` / `munnaos login:` lines. If ready fires, parsing is
  missing the `failed` branch (see `UbuntuFirstBootCheck`).
- If GDM never came up, the install may have failed midway; look for `failed`
  in the log.

**VM boots with no network**
- `gvproxy` not started: check `Options.network` / `--no-net` and the
  `needsDisk` condition above. Guest check: the console should print
  `munnaos: network up` (from `munnaos-network-check.service`).
- In-headless dev boots without netplan/NetworkManager wait, allow ~10 s.

**SHA256 mismatch / download failure in the installer**
- The manifest pin and the published `.zst` disagree. The pin belongs to CI's
  build; a local rebuild has a different hash (base builds are not
  byte-reproducible).
- Verify: `bash scripts/test/ubuntu-manifest.sh --release` downloads the asset
  and compares. If it fails, adopt the CI-uploaded `UbuntuImage.json` (correct
  tag/url, sha matches `shasum -a 256` of the downloaded asset) — never re-pin
  from a local image. A mismatching `.part` is deleted automatically.
- Local testing after a rebuild: `./scripts/release-image.sh` writes
  `work/out/UbuntuImage.json`, which the dev binary `work/out/steamac-vm` reads
  automatically; the `.app` keeps reading its bundled committed pin unless
  rebuilt. For CLI runs pass `--image-manifest work/out/UbuntuImage.json`.

**Reset: "the disk is locked" / refused / slow**
- `DiskLock` takes an exclusive `flock`; a running VM (or stale process) holding
  the disk makes reset refuse — quit the VM first.
- Reset with a missing `<disk>.zst` re-downloads the asset inside the headless
  supervisor (known minor: no progress window). Keep the cached `.zst` next to
  the disk to avoid it.
- After reset, `/home` must keep the same inode/stat; the slow test proves it
  with `debugfs`. If root is not rebuilt, check the supervisor applied
  `reset.disk` and recreated the config disk.

**`--selftest-settings` reports `disk shrink` failures**
- Pre-existing (reproduces on `m2`), unrelated: 5 checks about GPT remaining
  selectable after shrink crashes. `ubuntu-installer-ui.sh` reports them and
  passes. Do not "fix" them unless the task is disk shrink.

**Display-presets check fails sporadically**
- Known intermittent selftest; rerun before investigating.

**Installer UI screenshot test fails**
- Blank/low-colour image: the gate requires 20+ sample colours. Make sure your
  `--selftest-out` is a fresh `mktemp -d`; a missing render is a real bug.

**Build failures**
- `actool not found` → Xcode 26+ / `DEVELOPER_DIR`.
- Missing `libkrun.h` / dylibs → build `host/libkrun/build.sh`.
- Stale/missing receipts from `bundle.sh` → rerun the named guest step.
- Docker/OrbStack errors → start OrbStack; linux/arm64 `--privileged`.
- `debugfs` missing → `PATH=/opt/homebrew/opt/e2fsprogs/sbin:$PATH`.
- GNU tools shadowing BSD (`stat`, `ar`, `ln`) → use portable forms (`wc -c`).

**App says "already running"**
- `AppBundle.alertIfLaunchedFromFinder` — another instance or the launch
  marker is present; quit existing instances.

**Guest first boot has no user / user cannot sudo**
- The installer must create/patch the user with `-G sudo,adm` and
  `usermod -aG sudo,adm`, failing if `id -nG` lacks `sudo`; `tests/ubuntu-image.sh`
  greps the shipped script for `sudo,adm`. `munnaos-firstboot` handles the
  no-config-disk dev path only.

**Shared folder mount point rejected**
- Valid paths are subdirectories of `/home/` or `/mnt/` (e.g.
  `/home/<user>/MacShare`, `/mnt/macshare`), no trailing slash, no spaces or
  `..`. Default is `/mnt/macshare`. Stale `--help` text still mentions
  `/home/steamos/MacShare` — code is authoritative.

**Wrong default paths / strings in `--help` or UI**
- `--help` text lives in `Options.swift`; UI strings in `SettingsWindow.swift`,
  `Settings.swift`, `AppBundle.swift`, `main.swift`, `Supervisor.swift`,
  `Progress.swift`, `InstallWindow.swift`, `ResetWindow.swift`. After editing
  strings run `host/launcher/build.sh` (syncs `Localizable.xcstrings`) and
  `bash tests/branding.sh`.

## Known limitations (don't chase as bugs)

- No `sshd` in the base image; inherited `--ssh-port` is a no-op.
- Preview builds are ad-hoc signed; Gatekeeper may require right-click → Open.
- No telemetry / empty Sentry DSN.
- Dead engine streaming/game-profile files are kept by decision.
