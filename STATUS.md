# STATUS (the agent updates this file; the owner can just read it)

Legend: [ ] todo · [x] done with evidence · [~] done but UNVERIFIED (say why)

## Phase 0 — Prepare the Mac
- [~] bootstrap.sh passes (Apple Silicon, macOS 13+, Swift toolchain, git)
  - Owner ran `bash scripts/bootstrap.sh` on their Mac: OK Apple Silicon, macOS 27.3, Xcode developer tools, Swift 6.4.4, git, gh → READY. One bug found: `df -g` is not supported by macOS df, so free space showed `?`; changed to portable `df -Pk` (syntax-checked and value computed on Linux) — needs a quick re-run on the Mac to confirm the fixed free-space line.

## Phase 1 — Prove a Linux VM boots from our own app
- [~] Swift package builds
  - `MunnaCore` builds and 25 unit tests pass on Linux ARM64 with Swift 6.0.3 (`swift test` → `Executed 25 tests, with 0 failures`), including 9 new update-checker tests. On the owner's Mac (2026-12-20, Swift 6.4.4) `bash scripts/verify.sh` printed `PASS: swift build` and `PASS: app bundle builds and signs`, but `FAIL: swift test`: 25 tests, 3 failures (1 unexpected). Which tests failed was not yet shown (log tail cut them off); `verify.sh` now prints failing test names/assertions. Needs the failing lines from the Mac to fix.
- [~] App is signed with the virtualization entitlement and opens a window
  - `scripts/build_app.sh` fixed and verifies the entitlement after signing; owner's Mac run printed `PASS: app bundle builds and signs` (2026-12-20). Opening the window / first run still unverified.
- [ ] An ARM64 Ubuntu desktop ISO boots inside the window (throw-away test)
  - Needs the Mac app to build first and a >1 GB download (agent will tell the owner before downloading).

## Phase 2 — Base image pipeline (GitHub)
- [x] Decide GitHub owner/repo (see DECISIONS.md)
  - Owner initially chose `arafsk/munnaos-images`, then asked on 2026-12-20 to rename it to `MunnaOS Desktop`. GitHub does not allow spaces in repository names, so the owner chose **`MunnaOS-Desktop`**; local folder is already "MunnaOS Desktop". App manifest URL and update-check URL, tests and docs updated to `arafsk/MunnaOS-Desktop`; local git remote updated too. GitHub must still be renamed by the owner (Settings → General → Repository name); GitHub redirects the old URLs automatically.
  - The repo is now **public**: verified from this sandbox 2026-12-20 (`git ls-remote` returned HEAD `247715e`, matching local; repo page HTTP 200), so the app can download without a GitHub login.
- [x] build-ubuntu-arm64.sh works in GitHub Actions (arm64 runner)
  - Script fixed: installs `overlayroot` and writes `/etc/overlayroot.local.conf`, proper chroot mounts, debootstrap keyring handling, default `munna` user + GDM auto-login, per-unit `systemctl enable`. Workflow fixed: disk cleanup, tag validation, manifest-tool test step, `ubuntu-24.04-arm` runner, `chown` of `out/` after the sudo build. Third Actions run (2026-12-20, owner confirmed step 2 done) succeeded end to end and published release `munnaos-desktop-base-20261220-2`; its real `manifest.json` was fetched and decoded by the actual `BaseImageManifest.decode` (see next item). Review fixes included in that run: mount unit renamed to `mnt-macshare.mount`, `/mnt/macshare` created, `xserver-xorg` + `WaylandEnable=false` (X11 desktop).
- [x] Release contains split image parts + manifest.json + overlay template
  - Real `manifest.json` from release `munnaos-desktop-base-20261220-2` (tag shown in its asset URLs) fetched 2026-12-20 and decoded with `MunnaCore.BaseImageManifest.decode`: `OK id=ubuntu-24.04-arm64-desktop-20261220 parts=2 imageSize=12884901888 template=262032`; part sizes 1,992,294,400 (at the 1900 MiB limit) and 1,670,779,877; total download 3,664,073,777 bytes (3.41 GiB). `base-image/make_manifest.py` + 4 Python tests still pass on Linux; overlay template tested with `e2fsprogs` 1.47.2. Caveat: the GitHub repo is currently **private**, so the permanent URL `https://github.com/arafsk/munnaos-images/releases/latest/download/manifest.json` and the part URLs return 404 without a GitHub login from this sandbox; the manifest was read through the temporary signed asset URL the owner pasted (already expired; contains a token, not stored in the repo). The repo must be made public before the app can download without login.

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
1. **Rename the GitHub repository to `MunnaOS-Desktop`** (you asked for "MunnaOS Desktop"; GitHub doesn't allow spaces). The repo is already public — thank you. Open https://github.com/arafsk/munnaos-images/settings, **General → Repository name**, type `MunnaOS-Desktop`, click **Rename**. Then in Terminal in the "MunnaOS Desktop" folder on your Mac run:
   ```
   git remote set-url origin https://github.com/arafsk/MunnaOS-Desktop.git
   git push origin main
   ```
   (This pushes the latest source, licence and renamed links.)
2. **Build and test the app on your Mac.** In Terminal in the "MunnaOS Desktop" folder run:
   ```
   bash scripts/verify.sh
   bash scripts/build_app.sh
   ```
   (optional: `bash scripts/make_dmg.sh` to create the installer DMG in `dist/`).
   `verify.sh` previously failed 3 of 25 tests; it now prints the exact failing test lines — copy those lines into the chat and type `BUILD` again so I can fix them. Ignore `PASS: swift build` / `PASS: app bundle builds and signs` only if a `FAIL` is shown.
3. **First real run**: open `dist/MunnaOS Desktop.app`, click **Get Ubuntu**, and wait. This downloads **about 3.41 GiB (3.66 GB)** — more than 1 GB, so this is the notice — and then unpacks a 12 GB image; 40 GB free disk is recommended. When it finishes, tell me whether the Linux desktop appears in the window (a screenshot or yes/no), and whether the shared folder, copy/paste, window resize and sound work.
4. Optional quick re-check from earlier: run `bash scripts/bootstrap.sh` on the Mac once to confirm the fixed free-space line shows a number (not `?`).

## Log (newest first)
- 2026-12-20: Owner made the repo public, pushed `247715e`, and asked to rename it to "MunnaOS Desktop". GitHub forbids spaces, so owner chose `MunnaOS-Desktop`; updated manifest URL, update-check URL, docs and test mocks to `arafsk/MunnaOS-Desktop`, and local `origin`. `verify.sh` now prints failing Swift test names/assertion lines. Owner's Mac `verify.sh`: `swift build` and app signing PASS, `swift test` fails 3 of 25 (details needed; asked owner to rerun).
- 2026-12-20: Owner confirmed workflow run succeeded (release `munnaos-desktop-base-20261220-2`) and chose **Apache-2.0** (`LICENSE` added, README + DECISIONS updated). Real `manifest.json` validated with `BaseImageManifest.decode` (2 parts, 12 GiB image, 262032-byte overlay template, 3.41 GiB download). Found repo is still private: permanent manifest/part URLs return 404 without login (signed URL from the owner expires and is not stored). App still needs its first macOS build and first run on the owner's Mac.
- 2026-12-20: Phase 8 update check: `MunnaCore.UpdateChecker` + 9 mock-network tests (25 Swift tests pass), app menu/banner/launch check wired (syntax-checked only). Phase 9: wrote `docs/09-USER-GUIDE.md` and `docs/10-TROUBLESHOOTING.md`, updated README/docs. Base image review fixes: renamed invalid systemd mount unit to `mnt-macshare.mount`, create `/mnt/macshare` in the build script, added `xserver-xorg` + `WaylandEnable=false` (X11 desktop for clipboard/resize). `scripts/verify.sh` → 8 PASS, `ALL CHECKS PASSED` on Linux.
- 2026-12-20: Fixed and unit-tested `MunnaCore` on Linux ARM64 (Swift 6.0.3): cross-platform SHA-256, resumable downloader with retries/progress, manifest validation, installer pipeline (join + gunzip + verify + read-only + cleanup), profiles and Reset. 16 Swift tests + 4 Python manifest tests pass; `scripts/verify.sh` passes on Linux.
- 2026-12-20: Fixed Mac app drafts (`VMController`, `AppModel`, `ContentView`, `App`): machine identifier persistence, EFI variable store, `requestStop` throws/canRequestStop, force stop, macOS 14 guards, first-run download/progress/error UI, menu commands. Syntax-checked only (macOS-only frameworks unavailable on Linux).
- 2026-12-20: Fixed base-image build script, manifest tool, overlay template script, GitHub Actions workflow, packaging scripts, docs (asset names, overlay config, testing). Full image build and macOS build need a Mac/GitHub and are marked UNVERIFIED.
