# STATUS (the agent updates this file; the owner can just read it)

Legend: [ ] todo · [x] done with evidence · [~] done but UNVERIFIED (say why)

## Phase 0 — Prepare the Mac
- [~] bootstrap.sh passes (Apple Silicon, macOS 13+, Swift toolchain, git)
  - Owner ran `bash scripts/bootstrap.sh` on their Mac: OK Apple Silicon, macOS 27.3, Xcode developer tools, Swift 6.4.4, git, gh → READY. One bug found: `df -g` is not supported by macOS df, so free space showed `?`; changed to portable `df -Pk` (syntax-checked and value computed on Linux) — needs a quick re-run on the Mac to confirm the fixed free-space line.

## Phase 1 — Prove a Linux VM boots from our own app
- [~] Swift package builds
  - `MunnaCore` builds and 25 unit tests pass on Linux ARM64 with Swift 6.0.3 (`swift test` → `Executed 25 tests, with 0 failures`), including 9 new update-checker tests. The SwiftUI app target is macOS-only (`Package.swift` `#if os(macOS)`), so it cannot be compiled here; all app sources pass `swiftc -parse` (syntax only). Needs a real `swift build` on the Mac.
- [~] App is signed with the virtualization entitlement and opens a window
  - `scripts/build_app.sh` fixed and now verifies the entitlement after signing; never run on macOS. UNVERIFIED.
- [ ] An ARM64 Ubuntu desktop ISO boots inside the window (throw-away test)
  - Needs the Mac app to build first and a >1 GB download (agent will tell the owner before downloading).

## Phase 2 — Base image pipeline (GitHub)
- [x] Decide GitHub owner/repo (see DECISIONS.md)
  - Owner chose `arafsk/munnaos-images` (https://github.com/arafsk/munnaos-images.git); app manifest URL updated to `https://github.com/arafsk/munnaos-images/releases/latest/download/manifest.json`.
- [~] build-ubuntu-arm64.sh works in GitHub Actions (arm64 runner)
  - Script fixed: installs `overlayroot` and writes `/etc/overlayroot.local.conf` (syntax checked against overlayroot 0.18 package docs/initramfs script), proper chroot mounts (`/dev`, `/dev/pts`, `/proc`, `/sys` rbind), debootstrap keyring handling, default `munna` user + GDM auto-login, systemd units enabled individually, `munna-macshare.mount` options fixed. Workflow fixed: disk cleanup, tag validation, manifest-tool test step, `ubuntu-24.04-arm` runner. First GitHub Actions run on `arafsk/munnaos-images` reached "Base system installed successfully" then failed: the chroot heredoc was unquoted, so the outer shell tried to expand `$g` and hit `g: unbound variable`; cleanup also failed on busy mounts. Fixed: heredoc is now quoted (`<<'CHROOT'`) with `DESKTOP_PKG`/`GUEST_USER`/`GUEST_PASSWORD` passed via `env`, and cleanup unmounts deepest mounts first with recursive/lazy fallback. Second Actions run passed the whole base-image build step (including the chroot package install and bootloader steps) and failed at "Build overlay template" with `truncate: cannot open 'out/overlay-template.img': Permission denied` because the `sudo` build created `out/` owned by root. Workflow now runs `sudo chown -R "$(id -u):$(id -g)" out` after the build. UNVERIFIED until the next Actions run: this Linux container has no loop devices (`/dev/loop*` absent), so the full image build could not run here. Review fixes (2026-12-20): the shared-folder mount unit was wrongly named `munna-macshare.mount` (systemd requires `mnt-macshare.mount` for `/mnt/macshare`) and the build script now creates `/mnt/macshare`; added `xserver-xorg` + `WaylandEnable=false` so the guest uses X11 (reliable spice-vdagent clipboard/resize, no 3D for Wayland). `scripts/verify.sh` checks the mount unit name and passes on Linux; the next Actions run must rebuild the image and confirm the desktop boots.
- [~] Release contains split image parts + manifest.json + overlay template
  - `base-image/make_manifest.py` rewritten and tested: `python3 base-image/test_make_manifest.py` → 4 tests OK (parts, manifest schema, checksums, SHA256SUMS, stale cleanup). `base-image/make-overlay-template.sh` tested on Linux (`e2fsprogs` 1.47.2): produced a valid ext4 template labelled `munna-overlay`. Actual GitHub Release not published yet (needs repo + auth).

## Phase 3 — Overlay disk
- [~] Sparse overlay disk created per profile on first run
  - Core verified on Linux: `swift test` covers sparse creation (logical 1 GiB, allocated < 10 MiB), template clone + extend, profile folder/`profile.json`, reset. First run through the Mac app not yet run.
- [ ] Guest mounts base read-only + overlay writable; changes persist after reboot
  - Base image config and VM disk order (read-only base vda, read-write overlay vdb) are written; needs the built image and a real Mac VM test.
- [~] Overlay grows on use; Reset works
  - Reset verified by unit test: removes `overlay.img`, `efi-vars.fd`, `machine-id.bin`, keeps `profile.json`, and recreates a clean overlay. Overlay growth on a real guest needs a Mac VM test.

## Phase 4 — Download + first-run flow
- [x] Manifest fetch, resumable download, checksum verify, unpack
  - `swift test` on Linux: 8 downloader/installer tests pass, covering manifest fetch/validation, streaming download with progress, HTTP Range resume, retry after a dropped connection, checksum rejection, HTTP error, bad gzip, and a full mock-network install (split gzip parts + overlay template → verified read-only `base.img` + `manifest.json`, temp downloads removed). Real GitHub download still needs the published Release.
- [~] Friendly progress screen and error messages
  - Implemented in `AppModel.swift`/`ContentView.swift` (Get Ubuntu, per-part progress, Cancel, Try again, friendly network/disk/checksum messages, Advanced manifest URL field). Syntax-checked only; not compiled or viewed on macOS.

## Phase 5 — Desktop experience
- [~] Auto-resize display, clipboard sharing, shared folder, sound, network
  - Implemented: NAT network, VirtIO GPU, sound output, keyboard/mouse with `capturesSystemKeys`, auto-resize (`automaticallyReconfiguresDisplay`, guarded macOS 14+), SPICE clipboard port (`isConsole = false`, guarded macOS 14+), virtiofs shared folder tag `macshare` + guest mount unit `mnt-macshare.mount` for `/mnt/macshare` (renamed from the invalid `munna-macshare.mount`, mount point created in the build script), guest X11 session (`WaylandEnable=false`, `xserver-xorg`) for clipboard/auto-resize, menu items Start/Stop/Force Stop/Reset System/Open Shared Folder. Syntax-checked only; no Mac compile or visual test yet.

## Phase 6 — Performance tuning
- [~] Defaults for CPU/RAM, disk cache settings, guest tweaks (docs/05-PERFORMANCE.md)
  - Defaults implemented: CPU = half the Mac's cores (min 2), RAM = 1/3 of Mac RAM (min 4 GB), clamped to Virtualization.framework limits; guest `noatime`, `zram-tools`, apt daily timers disabled. No measurements yet (needs real Mac; docs/05 says measure before/after).

## Phase 7 — More distros
- [ ] Fedora ARM64
- [ ] Arch Linux ARM

## Phase 8 — Packaging
- [~] .app + DMG build
  - `scripts/build_app.sh` and `scripts/make_dmg.sh` fixed (macOS guard, entitlement check, DMG output check); cannot run on Linux. UNVERIFIED.
- [~] Update check against GitHub Releases
  - `MunnaCore.UpdateChecker` asks GitHub's release list, picks the newest stable `app-vX.Y.Z` release (ignores `base-*` image releases, drafts, pre-releases), sends only the app version in the User-Agent, prefers a `.dmg` asset, retries transient errors. Verified on Linux: 9 mock-network tests in `Tests/MunnaCoreTests/UpdateCheckerTests.swift` pass (`swift test` → 25 tests, 0 failures). App side: menu item "Check for Updates…", silent launch check, update banner with Download button, friendly 403/429 message — `swiftc -parse` only, needs a real Mac build and a published `app-*` release to see end to end.

## Phase 9 — Docs and polish
- [~] User guide, troubleshooting, final verify.sh
  - `docs/09-USER-GUIDE.md` and `docs/10-TROUBLESHOOTING.md` written in plain English (install, first run, desktop features, buttons/menu, file locations, uninstall, every error message + fix, updates, shared folder, reset). `README.md` updated with both docs and "Publishing an app update". `scripts/verify.sh` now also checks the mount unit name matches its `Where=` path and that the new source/doc files exist; Linux run passes: 8 checks including 25 Swift tests and 4 Python manifest tests → `ALL CHECKS PASSED`. Final macOS `verify.sh` (which builds and signs the app) still pending.

## NEEDS HUMAN
1. On your Mac, open Terminal in the "MunnaOS Desktop" folder and run `bash scripts/bootstrap.sh`. If a popup asks to install Xcode Command Line Tools, click **Install** and wait for it to finish (it may ask for your password). Then type `BUILD` again.
2. Sign in to GitHub on the Mac with `gh auth login`, then push this folder to `https://github.com/arafsk/munnaos-images.git` so GitHub Actions can build the base image. From the "MunnaOS Desktop" folder on the Mac: `git init && git add -A && git commit -m "Initial commit" && git branch -M main && git remote add origin https://github.com/arafsk/munnaos-images.git && git push -u origin main`. Then run the `build-base-image` workflow in the repo's Actions tab (or push a tag like `base-20261220-1`).
3. Confirm the app licence: Apache-2.0 is recommended (same as UTM). Reply with your choice when you type `BUILD` again.

## Log (newest first)
- 2026-12-20: Phase 8 update check: `MunnaCore.UpdateChecker` + 9 mock-network tests (25 Swift tests pass), app menu/banner/launch check wired (syntax-checked only). Phase 9: wrote `docs/09-USER-GUIDE.md` and `docs/10-TROUBLESHOOTING.md`, updated README/docs. Base image review fixes: renamed invalid systemd mount unit to `mnt-macshare.mount`, create `/mnt/macshare` in the build script, added `xserver-xorg` + `WaylandEnable=false` (X11 desktop for clipboard/resize). `scripts/verify.sh` → 8 PASS, `ALL CHECKS PASSED` on Linux.
- 2026-12-20: Fixed and unit-tested `MunnaCore` on Linux ARM64 (Swift 6.0.3): cross-platform SHA-256, resumable downloader with retries/progress, manifest validation, installer pipeline (join + gunzip + verify + read-only + cleanup), profiles and Reset. 16 Swift tests + 4 Python manifest tests pass; `scripts/verify.sh` passes on Linux.
- 2026-12-20: Fixed Mac app drafts (`VMController`, `AppModel`, `ContentView`, `App`): machine identifier persistence, EFI variable store, `requestStop` throws/canRequestStop, force stop, macOS 14 guards, first-run download/progress/error UI, menu commands. Syntax-checked only (macOS-only frameworks unavailable on Linux).
- 2026-12-20: Fixed base-image build script, manifest tool, overlay template script, GitHub Actions workflow, packaging scripts, docs (asset names, overlay config, testing). Full image build and macOS build need a Mac/GitHub and are marked UNVERIFIED.
