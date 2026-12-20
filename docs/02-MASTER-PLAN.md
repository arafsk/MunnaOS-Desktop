# 02 — Master Plan (agent: follow in order; tick items in STATUS.md)

General loop for every task: **do -> verify -> record -> tell the owner in one line.**

---
## Phase 0 — Prepare the Mac
Tasks
- Run `scripts/bootstrap.sh`. It checks: Apple Silicon, macOS >= 13, Swift toolchain (Xcode or Command Line Tools), git.
- If tools are missing, install what you can; if a popup/admin password is needed, add it to STATUS.md "NEEDS HUMAN".
Done when: bootstrap prints "READY".

## Phase 1 — Prove a Linux VM boots from our own app
Tasks
1. `swift build` the package (`MunnaCore` library + `MunnaOSDesktop` app). Fix compile errors (the draft code was never compiled).
2. `scripts/build_app.sh` -> `dist/MunnaOS Desktop.app`, ad-hoc signed with `packaging/Entitlements.plist` (needs `com.apple.security.virtualization`).
3. Temporary test: boot an official **ARM64** Ubuntu desktop ISO (or a cloud image) to the installer, using a scratch disk. Download only after telling the owner the size.
Done when: a Linux screen appears in the app window and the keyboard/mouse work. Save a screenshot path in STATUS.md.

## Phase 2 — Base image pipeline on GitHub
Tasks
1. Ask the owner ONCE for the GitHub owner/repo name; record in DECISIONS.md. Create the repo (needs `gh auth login` -> NEEDS HUMAN).
2. Make `base-image/build-ubuntu-arm64.sh` work on a GitHub-hosted ARM64 Linux runner (see `.github/workflows/build-base-image.yml`; confirm the runner label is currently valid). Read `docs/04-BASE-IMAGE-PIPELINE.md`.
3. Produce release assets: split compressed image parts, `manifest.json`, `overlay-template.img.gz`.
Done when: a tagged Release exists and `manifest.json` validates against the schema in docs/04.

## Phase 3 — Overlay disk (the core idea)
Read `docs/03-OVERLAY-DESIGN.md` first.
Tasks
1. Per profile, create `overlay.img` as a sparse file (clone `overlay-template.img` if present, then extend to the size limit; default limit 256 GB, user-changeable).
2. Attach base READ-ONLY as first disk and overlay as second disk; boot; confirm the guest root is an overlay mount.
3. Acceptance tests (record evidence):
   a. Install a package inside Linux, shut down, start again: it is still installed.
   b. `ls -ls overlay.img` shows allocated size growing while the logical size stays at the limit.
   c. The base image file's checksum is unchanged after use.
   d. "Reset" (delete overlay, create a fresh one) returns a clean system.
4. If a/b/c cannot be achieved, evaluate Option B (UTM/qcow2) and write the finding in DECISIONS.md.
Done when: all four acceptance tests pass.

## Phase 4 — Download and first-run flow
Tasks
1. Fetch `manifest.json` from the GitHub Release (latest, or pinned in app settings).
2. Resumable download of all parts (URLSession), progress UI, SHA-256 check per part, join, decompress (`/usr/bin/gunzip`), verify final image checksum, mark read-only.
3. First-run screen: "Get Ubuntu" -> progress -> "Starting your desktop".
4. Clear errors (no internet, disk full, checksum mismatch) with a Retry button.
Done when: deleting `~/Library/Application Support/MunnaOS Desktop` and launching the app reproduces the full first run.

## Phase 5 — Desktop experience
Tasks: auto-resize display, shared clipboard (SPICE agent), shared folder (virtiofs, tag `macshare`), sound, NAT networking, Retina scaling option, sensible keyboard handling (`capturesSystemKeys`), menu items (Start, Stop, Force stop, Reset system, Open shared folder).
Guest side: make sure `spice-vdagent` and the virtiofs mount unit are in the base image.

## Phase 6 — Performance tuning
Read `docs/05-PERFORMANCE.md`. Measure before/after for each change (boot time, desktop smoothness, disk speed). Keep only changes that help; record numbers in DECISIONS.md.

## Phase 7 — More distros
Fedora ARM64 and Arch Linux ARM base images with an equivalent overlay mechanism (Fedora: dracut; Arch: mkinitcpio hook). Same manifest format; the app shows a distro picker.

## Phase 8 — Packaging
`scripts/build_app.sh`, `scripts/make_dmg.sh`; update check against GitHub Releases (send only the app version). Notarization is optional and NEEDS HUMAN (Apple Developer account).

## Phase 9 — Docs and polish
User guide (plain English), troubleshooting page, final `scripts/verify.sh`, update README and STATUS.
