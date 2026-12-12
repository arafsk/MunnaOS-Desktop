# M0 — Fork, Prune, Rebrand Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the upstream steamac tree into the MunnaOS Desktop repository: keep the engine, remove every Steam/SteamOS product surface, rebrand the app, and leave `main` with a build that launches and passes a branding/remnant gate.

**Architecture:** Preserve upstream git history, then prune in place. The libkrun/GPU/input/audio/disk engine stays; the Steam client, SteamOS installer, games, shaders, streaming and DXMT paths are deleted rather than hidden. Identity (bundle id, name, paths) changes in one mechanical pass so settings/logs stay consistent.

**Tech Stack:** Swift 6 / AppKit / Metal, libkrun C API, SwiftPM, bash build scripts, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`

## M0 as executed (2026-12-13)

Scope changed during execution: deleting the Steam/SteamOS subsystems cascaded
through ~50 files and contradicted the owner's "keep the engine, edit only what
is necessary" instruction. M0 therefore rebrands the engine and disables
telemetry, and **keeps** the SteamOS installer and product code (the prune
attempt is preserved on branch `prune-m0-spike`). Consequences:

- Tasks 4 and 5 are deferred to M1, when the Ubuntu image and boot path replace
  them; the plan's deletion steps should be executed then.
- The branding gate checks the launcher and build scripts only; Valve keys,
  screenshots and the upstream manual stay until M1.
- The preview is labelled a **SteamOS engine preview** in the README; the
  installer is not gated.
- The review of this tag required: update channel and Sparkle feed pinned to
  MunnaOS (not upstream), GPL archive naming, the actool preflight, the local
  report flow, permission strings, About attribution, and disabled in-app
  auto-update until a MunnaOS appcast and key exist.

## Global Constraints

- Apple silicon only; deployment target macOS 15.0.
- Ubuntu 26.04 LTS is the pinned guest baseline; M0 does not add the Ubuntu image yet.
- Product name: **MunnaOS Desktop**. Bundle id: `com.arafsk.munnaos`. Binary stays `steamac-vm` in M0 (internal rename is a later mechanical pass).
- No Valve/Steam strings, icons, screenshots or CA certificates may remain in the shipped tree.
- Project licence: Apache-2.0, with upstream attribution in `NOTICE`.
- Ad-hoc signing only in M0; notarization deferred.
- No telemetry. Sentry and game-stat uploads are removed, not disabled by default.
- Full Xcode 26+ is required for `actool` (app icon) and notarization; Command Line Tools alone can run `swift build` but not `bundle.sh`.
- Every commit must leave `swift build` green. Prune tasks delete code; they do not stub it.

## Review Focus

- **Dangling references after deletion:** the app must still launch and reach the main window; a missed call site is a crash on startup, not a warning.
- **Branding leaks:** "Steam", "Valve", "FX GAMES" and old bundle ids must not survive in UI strings, logs, paths or the appcast.
- **Settings/path consistency:** options defaults, log directory, support directory and report paths must all use the new identity, or preferences and reports silently scatter.
- **Licence/asset obligations:** upstream `LICENSE`/`NOTICE` stay; Valve-only assets (CA cert, screenshots) are removed; third-party notices still match the bundled libraries.
- **Build environment:** the build must fail loudly with a clear message when Xcode/`actool` is missing, instead of producing a broken bundle.

---

### Task 1: Import upstream history and publish `main`

**Files:**
- Create: `.gitignore` (append `.DS_Store`, `work/`)
- Create: `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md` (already present)
- Git: import `.git` from a full clone of `https://github.com/fxgl/steamac.git`

**Interfaces:**
- Produces: `main` with upstream history + one MunnaOS commit; `origin` → `arafsk/MunnaOS-Desktop`; `upstream` → `fxgl/steamac`.

- [ ] **Step 1: Clone the full upstream history outside the project**

```bash
git clone https://github.com/fxgl/steamac.git /private/var/folders/df/t8cd3_050tx59r8mztr_k5k80000gn/T/opencode/munnaos-fork
cd /private/var/folders/df/t8cd3_050tx59r8mztr_k5k80000gn/T/opencode/munnaos-fork
git remote rename origin upstream
```

- [ ] **Step 2: Copy the worktree (not `.git`) over the project directory**

```bash
rsync -a --exclude .git /private/var/folders/df/t8cd3_050tx59r8mztr_k5k80000gn/T/opencode/munnaos-fork/ /Users/sk/Documents/Work-With-AI/MunnaOS-Desktop/
```

Expected: `build.sh`, `host/`, `guest/`, `manual/` appear; `docs/superpowers/specs/...` is untouched (rsync does not delete).

- [ ] **Step 3: Move the git database in and remove macOS litter**

```bash
cd /Users/sk/Documents/Work-With-AI/MunnaOS-Desktop
mv /private/var/folders/df/t8cd3_050tx59r8mztr_k5k80000gn/T/opencode/munnaos-fork/.git .git
rm -f .DS_Store
printf '\n.DS_Store\nwork/\n' >> .gitignore
```

- [ ] **Step 4: Point remotes at the new repo and make `main`**

```bash
git remote add origin git@github.com:arafsk/MunnaOS-Desktop.git
git branch -M main
git status --short
```

Expected: modified `.gitignore`; untracked `docs/superpowers/`.

- [ ] **Step 5: Commit the design and repo hygiene**

```bash
git add .gitignore docs/superpowers
git commit -m "docs: add MunnaOS Desktop design and repo hygiene

Fork of fxgl/steamac (Apache-2.0); design covers Ubuntu 26.04 LTS guest,
sparse raw disk, Venus GPU path and ad-hoc signed preview distribution."
```

- [ ] **Step 6: Verify history, then push**

Run: `git log --oneline -3` and `git remote -v`
Expected: upstream commits + the new docs commit; `origin` = `arafsk/MunnaOS-Desktop`, `upstream` = `fxgl/steamac`.

Run: `git push -u origin main`
Expected: branch `main` tracks `origin/main`.

---

### Task 2: Add the branding/remnant gate first

**Files:**
- Create: `tests/branding.sh` (chmod +x)
- Test: the script itself

**Interfaces:**
- Produces: `tests/branding.sh`, exit 0 only when the tree is rebranded and free of Steam product strings; used by CI and later tasks.

- [ ] **Step 1: Write the failing gate**

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

fail=0
check() { if eval "$2"; then echo "FAIL: $1"; fail=1; fi; }

# Identity
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' host/launcher/Info.plist)" == "com.arafsk.munnaos" ]] || { echo "FAIL: bundle id"; fail=1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' host/launcher/Info.plist)" == "MunnaOS Desktop" ]] || { echo "FAIL: bundle name"; fail=1; }

# No Steam product strings in source, scripts, plists or docs (licence/NOTICE exempt)
gap=$(grep -rInE 'FX Steam Launcher|es\.fxgam\.steamac|SteamOSLicense|RaucBundle' \
  --include='*.swift' --include='*.plist' --include='*.sh' --include='*.md' \
  --exclude-dir=.git --exclude=LICENSE --exclude=NOTICE . || true)
[[ -z "$gap" ]] || { echo "FAIL: remnants:"; echo "$gap"; fail=1; }

# Steam/Valve visual assets and CA material must be gone
[[ ! -e scripts/keys ]] || { echo "FAIL: Valve keys present"; fail=1; }
grep -rIl 'Valve Corporation' docs/media 2>/dev/null && { echo "FAIL: Valve media"; fail=1; }

# Telemetry endpoints must be gone
grep -rIn 'sentry\.fxgam\.es\|steamcommunity\|steampowered' \
  --include='*.swift' --include='*.sh' --exclude-dir=.git . && { echo "FAIL: telemetry/Steam endpoint"; fail=1; }

exit "$fail"
```

- [ ] **Step 2: Run it to verify it fails**

Run: `bash tests/branding.sh`
Expected: FAIL lines for bundle id/name and remnants; exit 1.

- [ ] **Step 3: Commit the gate**

```bash
git add tests/branding.sh
git commit -m "test: add branding and Steam-remnant gate"
```

---

### Task 3: Rename identity (bundle, paths, menu, reports)

**Files:**
- Modify: `host/launcher/Info.plist`
- Modify: `host/launcher/build.sh`, `bundle.sh`, `dist.sh`, `appcast.sh`, `licenses.sh`
- Modify: `host/launcher/Sources/steamac-vm/Options.swift`
- Modify: `host/launcher/Sources/steamac-vm/Report.swift`
- Modify: `host/launcher/Sources/steamac-vm/CrashReportingView.swift`
- Modify: `host/launcher/Sources/steamac-vm/main.swift`

**Interfaces:**
- Produces: `com.arafsk.munnaos`, display name `MunnaOS Desktop`, logs at `~/Library/Logs/com.arafsk.munnaos/`, support at `~/Library/Application Support/MunnaOS/`, defaults domain `com.arafsk.munnaos`. Binary/target stay `steamac-vm`.

- [ ] **Step 1: Change the bundle identity**

In `host/launcher/Info.plist`, set:

```xml
<key>CFBundleIdentifier</key><string>com.arafsk.munnaos</string>
<key>CFBundleName</key><string>MunnaOS Desktop</string>
<key>CFBundleDisplayName</key><string>MunnaOS Desktop</string>
```

If `CFBundleExecutable` names `steamac-vm`, leave it (internal name for M0).

- [ ] **Step 2: Rename the app in scripts**

Replace every `FX Steam Launcher` with `MunnaOS Desktop` in `build.sh`, `bundle.sh`, `dist.sh`, `appcast.sh`; replace the licence index title in `licenses.sh`. Keep `STEAMAC_*` environment variables in M0 (mechanical rename is a later pass) unless a line is user-visible.

- [ ] **Step 3: Point persisted paths at the new identity**

In `Options.swift`, replace the defaults-domain comment and any `es.fxgam.steamac` literal with `com.arafsk.munnaos`; cache path `~/Library/Caches/com.arafsk.munnaos`.
In `Report.swift`, change the report directory and report header to `com.arafsk.munnaos` / `# MunnaOS Desktop problem report`.
In `CrashReportingView.swift`, remove the Sentry server sentence and the Sentry toggle (Task 5 deletes the implementation).

- [ ] **Step 4: Update the menu and window copy**

In `main.swift` (and the main-menu builder it calls), replace `FX Steam Launcher` with `MunnaOS Desktop`; the About panel gets `MunnaOS Desktop` and "based on FX Steam Launcher (Apache-2.0)".

- [ ] **Step 5: Build and run the gate**

Run: `cd host/launcher && swift build`
Expected: PASS (or a missing-Xcode error only when bundling, not compiling).

Run: `bash tests/branding.sh`
Expected: still FAIL only for remnants that Task 4 deletes (report them; do not hide them).

- [ ] **Step 6: Commit**

```bash
git add host/launcher
git commit -m "feat: rebrand the app identity and persisted paths"
```

---

### Task 4: Delete the streaming subsystem

**Files:**
- Delete: `host/launcher/Sources/steamac-vm/Stream/` (whole directory)
- Delete: `RemotePlayPacket.swift`, `RemotePlayRelay.swift`, `RemotePlaySelfTest.swift`, `GameStreamHost.swift` if outside `Stream/`
- Modify: `host/launcher/Package.swift` (drop `CEnet`, `CNanors` targets and `VideoToolbox`/`Network` links used only by streaming)
- Delete: `host/launcher/Sources/CEnet/`, `Sources/CNanors/`, `fetch-enet.sh`, `fetch-nanors.sh`
- Modify: `Options.swift`, `SettingsWindow.swift`, `main.swift`, `SelfTest.swift` (remove streaming flags/tabs/selftests and every call site)

**Interfaces:**
- Produces: no Moonlight/Remote Play code, no ENet/nanors dependency; VM window, input, audio, disk and GPU untouched.

- [ ] **Step 1: Delete the files and targets**

```bash
rm -rf host/launcher/Sources/steamac-vm/Stream \
       host/launcher/Sources/CEnet host/launcher/Sources/CNanors \
       host/launcher/fetch-enet.sh host/launcher/fetch-nanors.sh
rm -f host/launcher/Sources/steamac-vm/RemotePlay*.swift
```

Remove the `CEnet` and `CNanors` targets and their dependencies from `Package.swift`, plus `.linkedFramework("Network")` and `("VideoToolbox")` if no other file uses them (check with `grep -rn "import Network\|import VideoToolbox"`).

- [ ] **Step 2: Remove call sites until it compiles**

Run: `cd host/launcher && swift build 2>&1 | head -40`
Delete streaming flags, settings tab cases, menu items and self-test dispatch entries named in the errors. Do not stub: if a setting exists only for streaming, remove it end-to-end.

- [ ] **Step 3: Verify the build is green**

Run: `cd host/launcher && swift build`
Expected: `Build complete!`

- [ ] **Step 4: Commit**

```bash
git add -A host/launcher
git commit -m "refactor: remove Moonlight/Remote Play streaming"
```

---

### Task 5: Delete SteamOS install, Steam client and gaming surfaces

**Files:**
- Delete: `SteamOSLicense.swift`, `RaucBundle.swift`, `SteamClientView.swift`, `GameProfiles.swift`, `GameStats.swift`, `GameStatsStore.swift`, `GamesTab.swift`, `ShaderStore.swift`, `ShaderCompiles.swift`, `FailedShaderAttachments.swift`, `GameModeDiagnostics.swift`, `GamePause.swift`, `CrashReporting.swift` + `CrashReportingView.swift` (Sentry removal; keep `Report.swift`)
- Delete: `host/dxmt/`, `wmtr/`, `host/shader-store/`, `guest/fossilize/`, `host/vrhost/`, `guest/vr/`, `services/game-stats/`
- Modify: `host/launcher/Package.swift` (drop Sentry dependency), `build.sh`/`bundle.sh`/`dist.sh` (drop dxmt/wmtr/Sentry steps), `SettingsWindow.swift` (remove Streaming/Games/Shaders tabs), `main.swift`, `Options.swift`, `VM.swift` (drop wmtr/DXMT branches), `guest/mesa/build.sh` (drop x86 step), `scripts/steps/30-layer.sh` (drop DXMT), `build.sh` (drop `dxmt` target)

**Interfaces:**
- Produces: launcher with General/Display/Mouse/Controller/Sound/Advanced only; no Steam client, SteamOS licence, RAUC, game stats, shader cache, DXMT, wmtr, Sentry.

- [ ] **Step 1: Delete product files and directories**

Run the `rm` commands above (one per line, from the repo root). Keep `Report.swift` (local problem reports), `Progress*.swift`, `Overlay*`, `Suspend*`, `Disk*`, input/audio/display files.

- [ ] **Step 2: Strip the package manifest**

Remove the Sentry dependency and its product from `Package.swift`; delete `.linkedFramework("Security")` only if nothing else uses it.

- [ ] **Step 3: Fix compile errors by deleting call sites**

Run: `cd host/launcher && swift build 2>&1 | head -60`
Remove SteamOS/licence/client/game/shader/DXMT/wmtr branches, settings and menu entries. The install assistant becomes a placeholder in M0 (M3 implements it): first launch with no disk shows an explanatory alert, not a dead button.

- [ ] **Step 4: Verify the gate and build**

Run: `cd host/launcher && swift build && cd ../.. && bash tests/branding.sh`
Expected: build PASS; gate PASS except Valve media/keys, fixed in Task 6.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "refactor: remove SteamOS, Steam client, gaming and telemetry code"
```

---

### Task 6: Prune the guest tree and assets

**Files:**
- Modify: `scripts/config.env` (replace Valve/SteamOS pins with Ubuntu 26.04 placeholders; remove RAUC keys)
- Delete: `scripts/keys/`, `docs/media/shot-*.jpg`, Steam/SteamOS screenshots and site game stats
- Modify: `scripts/build-image.sh`, `scripts/steps/*` (remove rootfs/RAUC/layer steps; leave disk/initramfs/check as the M1 starting point)
- Modify: `guest/initramfs/init` (remove A/B, RAUC, partsets, SteamOS overlay logic; leave a clear TODO stub for M1)
- Modify: `guest/progress-agent/src/*` (disable Steam/game/Proton modules; keep progress, clipboard, sleep, ui)
- Modify: `manual/`, `README.md` (replace SteamOS content with MunnaOS/Ubuntu; keep architecture where true)

**Interfaces:**
- Produces: no Valve pins or keys in the build; a guest tree that still contains the kernel, Mesa and agent sources, with Ubuntu image steps marked for M1.

- [ ] **Step 1: Remove Valve inputs**

Delete `scripts/keys`, the `STEAMOS_*` block in `scripts/config.env` (replace with `UBUNTU_RELEASE=26.04`, `UBUNTU_BASE_URL=`, `UBUNTU_BASE_SHA256=` placeholders), and the game-statistics/site assets.

- [ ] **Step 2: Cut SteamOS-only guest logic**

In `guest/initramfs/init`, remove the A/B slot selection, RAUC/partsets/overlay code and SteamOS cmdline synthesis; leave `mount root → resize → switch_root` as the M1 target with an explicit `TODO(M1)` comment. In `guest/progress-agent`, remove `steam*.rs`, `games.rs`, `collect_proton.rs`, `profiles.rs` and their dispatch.

- [ ] **Step 3: Rewrite the top-level docs**

`README.md`: one-paragraph product description, status "M0 — preview", build prerequisites, and the design/plan links. `manual/`: keep only architecture content that is still true; delete game/Steam pages.

- [ ] **Step 4: Verify no Valve references remain**

Run: `bash tests/branding.sh`
Expected: exit 0.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "refactor: prune SteamOS guest assets and rewrite docs for Ubuntu"
```

---

### Task 7: Make the build fail clearly without Xcode

**Files:**
- Modify: `host/launcher/build.sh` (preflight check)
- Modify: `README.md` (prerequisite line)

**Interfaces:**
- Produces: `bundle.sh`/`build.sh` exit 1 with `Xcode 26+ is required (actool not found); install Xcode and run sudo xcode-select -s /Applications/Xcode.app` before touching output.

- [ ] **Step 1: Add the preflight**

At the top of `host/launcher/build.sh`:

```bash
if ! xcrun --find actool >/dev/null 2>&1; then
    echo "error: Xcode 26+ is required (actool not found)." >&2
    echo "Install Xcode, then: sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi
```

- [ ] **Step 2: Verify both outcomes**

Run: `cd host/launcher && ./build.sh`
Expected on this Mac (CLT only): the error above, exit 1, no partial app bundle.

- [ ] **Step 3: Commit**

```bash
git add host/launcher/build.sh README.md
git commit -m "build: fail fast when Xcode/actool is missing"
```

---

### Task 8: CI and the M0 close-out

**Files:**
- Create: `.github/workflows/ci.yml`
- Create: `CONTRIBUTING.md` (replace upstream text with MunnaOS process, DCO)
- Create: `SECURITY.md`
- Modify: `README.md` (status badge, Preview note, Gatekeeper steps)

**Interfaces:**
- Produces: CI on `macos-15` (arm64) running `swift build` + `tests/branding.sh`; no full image build in CI (documented).

- [ ] **Step 1: Add the workflow**

```yaml
name: ci
on: [push, pull_request]
jobs:
  build:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
      - name: Branding gate
        run: bash tests/branding.sh
      - name: Build launcher
        run: cd host/launcher && swift build
```

- [ ] **Step 2: Document preview distribution**

README: ad-hoc signed; first launch needs right-click → Open (or System Settings → Privacy & Security → Open Anyway); no notarization yet.

- [ ] **Step 3: Run the full close-out locally**

Run: `bash tests/branding.sh && cd host/launcher && swift build`
Expected: both PASS.

- [ ] **Step 4: Commit and push**

```bash
git add .github CONTRIBUTING.md SECURITY.md README.md
git commit -m "ci: add branding gate and launcher build; document preview install"
git push
```

- [ ] **Step 5: Tag M0**

```bash
git tag -a m0 -m "M0: fork, prune, rebrand, green build"
git push origin m0
```

---

## Self-Review

- **Spec coverage:** M0 covers design §3 goal 9 (rebrand), §7.1 (remove dxmt/wmtr/shader/fossilize/vr/game-stats), §9 (remove SteamOS/Steam surfaces), §12 (licences/assets). M1–M4 items (Ubuntu image, boot, acceleration, reset, signing) are deliberately not in this plan.
- **Step scan:** each task ends with a runnable verification (`swift build`, `tests/branding.sh`, `git log`); deletion tasks state the exact files and forbid stubs.
- **Type consistency:** identity values are defined once in Task 3 and reused by the gate (Task 2) and CI (Task 8).
- **Review Focus:** dangling refs → compile step in Tasks 4/5; branding leaks → gate; path consistency → Task 3; licence/assets → Task 6; build environment → Task 7.
- **Proportion:** plan is shorter than the spec and carries only decisions (paths, names, values), not code bodies.
