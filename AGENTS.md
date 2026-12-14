# AGENTS.md — MunnaOS Desktop

## Start here
- Fresh session: invoke `@munnaos-resume` (or read `skills/munnaos-resume/STATE.md`); it holds the live milestone state, rulings, known defects and next tasks. Keep `STATE.md` updated and commit it with the work.
- Project skills live in `skills/` and are registered by `opencode.json`. Load the matching one before editing: `munnaos-architecture`, `munnaos-build`, `munnaos-test`, `munnaos-guest`, `munnaos-host`, `munnaos-release`, `munnaos-troubleshoot`.
- Design: `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`. Plans: `docs/superpowers/plans/`; archive plan workspaces under `.superpowers/sdd/archive/`, never delete them.
- `origin` is `git@github.com:arafsk/MunnaOS-Desktop.git` (upstream is `fxgl/steamac`). Work inline on `main` unless asked; tags mark milestones (`m0`…`m3`). Never force-push `main`, move a tag after its assets exist, or push without owner approval.

## Build / environment
- Use `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` when Xcode is not selected system-wide.
- Launcher build: `DEVELOPER_DIR=... ./host/launcher/build.sh` → `work/out/steamac-vm` and `work/out/MunnaOS Desktop.app`. Plain `swift build` is not enough: it links libkrun from `work/out/host`, and `build.sh` also extracts/syncs UI strings into `host/launcher/Localizable.xcstrings` and compiles `*.lproj` (commit the catalog with the code).
- Full tree: `./build.sh` builds guest then host (`./build.sh host` / `./build.sh guest` for one side). Host stack once: `host/libkrun`, MoltenVK, etc.; KosmicKrisp only on macOS 26+.
- Xcode 26+ is required (`actool` builds the app icon). Guest image builds need Docker/OrbStack with linux/arm64 + `--privileged`.
- GNU `ar`/`ln`/`stat` shadow BSD on this host; `debugfs`/`mke2fs` are at `/opt/homebrew/opt/e2fsprogs/sbin`.
- `gh` defaults to the upstream repo: always pass `-R arafsk/MunnaOS-Desktop`.
- UI strings: use `Text("…")` / `String(localized: "…")`; add ru + zh-Hans translations to `Localizable.xcstrings` (baseline `python3 host/launcher/l10n.py check` already reports ~244 missing older keys; don't add more).

## Where things live
- `host/launcher/Sources/steamac-vm/`: single Swift executable, app + VM supervisor. Entry `main.swift`; `Supervisor.swift` spawns one child process per boot (libkrun `_exit`s its process on poweroff/reboot). MunnaOS changes belong in `Ubuntu*.swift`, `InstallWindow.swift`, `ResetWindow.swift`, `ResetProgressWindow.swift`, `SettingsWindow.swift` where possible; keep inherited engine files and hide surfaces rather than deleting them.
- `guest/`: base-image build, integration files/systemd units/installer (`guest/integration/usr/local/sbin/munnaos-desktop-install`), mesa.
- `scripts/build-image.sh`: `builder`, `base`, `desktop`, `initramfs`; `scripts/test/ubuntu-*.sh`: focused VM/guest gates.
- `work/out/`: dev binary, app bundle, kernel/initramfs, base/desktop images, cached `*.zst`.

## Tests / gates
- Fast suite (run after every change): `bash tests/branding.sh`; UI/string changes also `bash scripts/test/ubuntu-installer-ui.sh`; `bash tests/ubuntu-image.sh`; `bash tests/ubuntu-desktop-image.sh`; `bash scripts/test/kernel-config.sh`; `bash scripts/test/ubuntu-boot.sh`; `bash scripts/test/ubuntu-install-cli.sh`; `bash scripts/test/ubuntu-reset.sh`; `bash scripts/test/ubuntu-manifest.sh` (add `--release` to check the published asset).
- Binary selftests: `./work/out/steamac-vm --selftest-ubuntu-image` (also `-disk`, `-config`); `./work/out/steamac-vm --selftest-settings --selftest-out "$(mktemp -d)"` must use a fresh output dir.
- Slow gates (`SLOW=1`, 15–30 min): `SLOW=1 bash scripts/test/ubuntu-install.sh` for firstboot/installer/config-disk/apt/user creation; `SLOW=1 bash scripts/test/ubuntu-reset.sh` for reset/root streaming; `bash scripts/test/ubuntu-boot-negative.sh` for recovery shell. Run them in background and report wall time.
- Known pre-existing failures: `--selftest-settings` fails 5 `disk shrink` checks (reproduces on `m2`); display-presets is intermittent. Do not treat those as regressions. The base-image contents gate is `tests/ubuntu-image.sh` (there is no `scripts/test/ubuntu-image.sh`).
- Fixes need a check that fails before and passes after (selftest in `SettingsSelfTest.swift`/`UbuntuFirstBootCheck.swift` and/or a shell assertion). Kill stray proxies between VM runs: `pkill -f "host/bin/gvproxy"`.

## Release / base image
- Pinned manifest: `host/launcher/Resources/UbuntuImage.json`; CI `base-image.yml` (tag `m*`) builds `munnaos-base-26.04.img.zst`, hashes it, and attaches the image + manifest to the GitHub release. Do not re-pin from a local build: the manifest hashes the compressed asset, which is not byte-reproducible. Keep adopting CI's uploaded manifest (`scripts/release-image.sh`).
- The `m3` tag tree carries the pre-CI local pin; `main` after `m3` has the CI pin.

## Hard rules / invariants
- No telemetry; ad-hoc signing is fine for preview builds. No Steam/SteamOS/Moonlight/DXMT in user-visible UI copy (`Steam Controller` hardware name is the only allowed remnant; `tests/branding.sh` gates it).
- Base image always carries patched Venus ICD + zink generator; console-only tests get no config disk. Installer is gated on `/dev/vdb` (config disk ≥ 4 KiB, padded to 4096, mode 0600).
- Reset keeps GPT/PARTUUIDs/`home` untouched; root is rebuilt from the compressed base and `<disk>.zst` is the cache. `--install-ubuntu` only prepares disk + config and exits; booting stays with the app/scripts.
- Progress contract: `BootProgress.consoleLine` and `InstallerModel.consoleLine` must both parse `munnaos-install: <pct> <text>`, `done`, and `failed <reason>`; a failed install must suppress `onReady`.
- Plan work is archived under `.superpowers/sdd/archive/`; never delete plan workspaces. Commit with conventional messages (`feat:`, `fix:`, `docs:`, `ci:`, `test:`) and update `STATE.md` with each piece of work.
