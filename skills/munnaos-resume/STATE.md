# MunnaOS Desktop — working state

Updated: 2026-12-15 (M4 hardening on `main`: installer/reset/help known defects fixed;
project skills landed in `f02ff4d` before this work — `STATE.md` hash had drifted from `2b9c203`)
Branch: `main` on top of `f02ff4d` · tag `m3` → `ab510e2` (the asset-building commit)
Remote: `origin` = `git@github.com:arafsk/MunnaOS-Desktop.git`

> **Keep this file current.** After every session or completed task, update the
> sections below and commit it with the work. A fresh agent only knows what is
> written here and in git.

## Milestones

| Milestone | Scope | State |
|---|---|---|
| M0 | Fork, prune SteamOS paths, rebrand, branding gate | Done — tag `m0` |
| M1 | Ubuntu 26.04 arm64 base image, initramfs, boot to console and GDM (llvmpipe) | Done — tag `m1` |
| M2 | Venus acceleration (patched ICD only), GNOME on zink, generator | Done — tag `m2` |
| M3 | In-app installer, first-boot desktop install, reset (keep `/home`), settings cleanup, release CI | Done — tag `m3` |
| M4 | Production: signing/notarization, Sparkle updates, CI/DMG, docs, security & licence review, upgrade paths | **Next — scope with owner; hardening fixes started** |

v1.0 = public repo, tagged release, DMG, website/README, support policy.

## What M3 delivered

- Installer: pinned manifest `host/launcher/Resources/UbuntuImage.json`; resumable
  download (`Range`) to `.part`; SHA256 verified before any disk write; streaming
  zstd decode (`CZstd` gained `czstd_stream_feed`) into a sparse GPT disk; atomic
  `.installing` staging; config disk `<disk>.config` (`MUNNAOS1`); base image
  cached as `<disk>.zst` beside the disk.
- First boot: `munnaos-desktop-install` installs `ubuntu-desktop-minimal` +
  Mesa/Vulkan tools, creates the user in `sudo,adm`, enables GDM, writes
  `/var/lib/munnaos/desktop-installed`, reboots. Progress lines
  `munnaos-install: <pct> <text>`; `failed <reason>` is a visible failure.
  apt uses `Acquire::Retries=3`, `http::Timeout=30`, package-count progress
  (30→75 %) every 15 s.
- Reset System (keep files): typed `RESET` confirmation; queues `reset.disk`;
  supervisor rebuilds root between boots with an exclusive `flock`; GPT,
  PARTUUIDs and the `home` partition stay byte-for-byte untouched; root tail
  hole-punched (zero-fill fallback) so old system data does not survive.
- CLI: `--install-ubuntu`, `--reset-ubuntu` (see `--help`).
- Settings: six tabs (General, Display, Mouse, Controller, Sound, Advanced);
  no visible Steam/Moonlight/DXMT strings (branding gate scans UI files);
  shared-folder mount accepts `/home/<user>/…` and `/mnt/…`.
- Release: tag CI builds the base image and attaches
  `munnaos-base-26.04.img.zst`, its `.sha256` and `UbuntuImage.json` to the
  release. Published at <https://github.com/arafsk/MunnaOS-Desktop/releases/tag/m3>.

## M4 hardening done 2026-12-15

- `--help`: `--share-mount` now says `/mnt/macshare` and roots `/home/`, `/mnt/`
  (no stale `/home/steamos/...`); `Options.shareMountSelfCheck` asserts the help text.
- Installer form: disk path has a "Choose…" save panel; Locale row added and
  validated; form selftest checks the Locale field and validation.
- Reset progress: supervisor shows `ResetProgressWindow` while the queued reset
  downloads a missing `<disk>.zst` and rebuilds root (headless skips the window);
  progress uses `UbuntuReset.downloadShare = 0.45`; selftest covers states and
  `ubuntu-installer-ui.sh` checks `settings-reset-progress.png`.
- New UI strings synced to `Localizable.xcstrings` with ru/zh-Hans translations
  (catalog kept in compact formatting; `l10n.py check` baseline still 244 missing
  keys from earlier milestones).

## Verified at M3 close

- Slow gates: `ubuntu-install.sh` PASS (user in `sudo`, apt progress, GDM);
  `ubuntu-reset.sh` SLOW PASS (1716 s; `/home` proven unchanged via `debugfs`,
  `.bashrc` inode/ctime/mtime identical).
- Fast suite green: branding, base image, desktop image, kernel-config, boot,
  install-cli fast, reset fast, installer UI, manifest (`--release`), selftests
  (`-ubuntu-image`, `-ubuntu-config`, `-ubuntu-disk`).
- Published asset end-to-end: `--install-ubuntu` with the pinned manifest
  downloaded from GitHub, verified, wrote the disk, guest installer started.

## Next moves (M4, suggested order — confirm scope with the owner)

1. Scope M4 with the owner (signing/notarization needs an Apple Developer ID;
   Sparkle feed/keys; DMG; CI for the app; docs; licence audit).
2. Release hardening: the manifest hashes the compressed asset, which is not
   byte-reproducible. Either keep adopting CI's uploaded `UbuntuImage.json`
   (documented) or move the pin to the logical image hash.
3. Add the missing failure-path tests from the design §13 (no network, mirror
   failure mid-install, retry, cancellation).
4. Then the M4 checklist: signing/notarized DMG, Sparkle appcast, CI for the
   app, manual/docs refresh, licence audit, security review, upgrade tests.

## Known defects and deferred items

- Pre-existing, not introduced by M3: `--selftest-settings` fails 5
  `disk shrink` checks (reproduces on `m2`); display-presets check is
  intermittent.
- `l10n.py check` reports 244 missing ru/zh-Hans translations from earlier
  milestone strings (not errors; new 2026-12-15 keys are translated).
- Inherited `--ssh-port` does nothing: the base image has no `sshd`.
- The `m3` tag tree has the pre-CI local pin; `main` after the tag carries the
  CI pin (`2b9c203`). Do not move `m3` — that would rebuild/overwrite the asset.
- Dead engine files (`Stream*.swift`, `GameProfile*.swift`, `ShaderStore.swift`,
  `GameStats.swift`) are kept by decision; hide surfaces, don't delete.

## Verified 2026-12-15 (hardening)

- Build OK (`host/launcher/build.sh`, dev binary + app bundle + l10n).
- `--selftest-settings`: only the 5 known disk-shrink failures.
- `bash tests/branding.sh` PASS; `bash scripts/test/ubuntu-installer-ui.sh`
  PASS (5 installer states + reset progress, no Steam words).
- `bash scripts/test/ubuntu-reset.sh` fast PASS;
  `--selftest-ubuntu-disk`, `--selftest-ubuntu-config`, `--selftest-ubuntu-image`
  PASS.

## Rulings that must not be silently reversed

- Inline execution on `main` (owner's choice); tags mark milestones.
- Base image always carries the patched Venus ICD + zink generator; console-only
  tests get no config disk.
- Installer is gated on `/dev/vdb` (config disk); `munnaos-firstboot` skips user
  creation when `/dev/vdb` is present.
- Config disk must be ≥ 4 KiB (kernel will not attach a smaller block device);
  padded to 4096 and mode 0600.
- `--install-ubuntu` prepares disk + config and exits; booting stays with the
  app/scripts.
- Reset keeps GPT/PARTUUIDs/`home`; root is rebuilt from the compressed base;
  `--reset-ubuntu` also takes `--config`.
- Verified base image cached as `<disk>.zst` for reset.
- `bundle.sh` ships `Resources/UbuntuImage.json`; dev binary reads the manifest
  beside itself.
- `release-image.sh` uses `wc -c` (GNU `stat` shadows BSD on this host).
- Moonlight pairing prompt keeps the protocol name (engine streaming UX, not
  Settings).
- Plan workspaces are archived under `.superpowers/sdd/archive/`, not deleted.

## Environment notes

- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` when Xcode is not
  selected system-wide.
- OrbStack/Docker with linux/arm64 + `--privileged` for guest image builds.
- `gh` defaults to the upstream repo — always pass `-R arafsk/MunnaOS-Desktop`.
- GNU `ar`/`ln`/`stat` shadow BSD here; `debugfs`/`mke2fs` live at
  `/opt/homebrew/opt/e2fsprogs/sbin`.
