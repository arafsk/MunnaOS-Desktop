# MunnaOS Desktop — Design

**Status:** approved (ad-hoc signing, notarization deferred)
**Date:** 2026-12-12
**Repo:** `git@github.com:arafsk/MunnaOS-Desktop.git`
**Upstream template:** `https://github.com/fxgl/steamac` (Apache-2.0, © 2026 FX GAMES FZ LLC)

---

## 1. Summary

MunnaOS Desktop is a macOS app for Apple silicon that installs and runs a full,
stock Ubuntu LTS desktop in a lightweight virtual machine. It is a fork of
`fxgl/steamac` (FX Steam Launcher), which already solves the hard parts: booting
a Linux guest on Hypervisor.framework through libkrun, presenting it in a Metal
window, forwarding input/audio/clipboard, and exposing a GPU-accelerated Vulkan
path through virglrenderer/Venus on Metal.

The fork keeps that engine and replaces the SteamOS product layer with Ubuntu:

- guest OS: Ubuntu 26.04 LTS desktop (GNOME), not SteamOS
- boot: a minimal initramfs that mounts an ext4 root and `switch_root`s, not
  SteamOS A/B slots, RAUC, partsets or overlays
- installer: download a small, reproducibly built Ubuntu Base image and install
  the desktop on first boot, not Valve's signed SteamOS image
- product surfaces: desktop VM app, not a Steam console
- branding: MunnaOS, not Steam/FX

The guiding rule from the product owner: **copy from steamac, edit only what is
necessary, and reuse its patches and packages where they still apply.**

---

## 2. Intent and why

The owner wants a production-ready, fully open-source macOS app that gives users
a normal Ubuntu desktop without leaving macOS: double-click, install, sign in to
a real Ubuntu session, keep working. steamac proves the VM + GPU stack works on
Apple silicon; rebuilding that from scratch would take months and repeat solved
bugs. Forking and pruning is the shortest credible route to a product.

Success looks like: a user downloads a signed DMG, clicks Install, waits for the
Ubuntu base image and the first-boot desktop install, and lands in a responsive
GNOME desktop where browsing, video, office work and development feel native.
They can grow the disk from the app, reset the system without losing files,
share a Mac folder, copy/paste between macOS and Ubuntu, and get app updates.
The repo is public, documented and buildable by contributors.

---

## 3. Goals, non-goals, anti-goals

### Goals (v1.0)
1. Install and boot Ubuntu 26.04 LTS (GNOME, Wayland) on Apple silicon, macOS 15+.
2. GPU-accelerated desktop through the inherited Venus/MoltenVK path; a software
   fallback (llvmpipe) must still boot if a driver is unavailable.
3. Dynamically sized disk: sparse raw image that grows on demand, with host-side
   grow/compact. No fixed preallocation.
4. Native-feeling integration: window resize, Retina, keyboard/mouse, audio,
   clipboard, shared Mac folder, suspend/resume, time zone/locale handoff.
5. First-run experience: choose disk location and size, user name/password;
   no terminal required. One pinned Ubuntu release; no version picker.
6. Reset system while keeping `/home` (reinstall the OS, preserve user files).
7. Distribution: ad-hoc signed DMG with documented Gatekeeper steps, Sparkle
   updates, crash reporting that is local-only unless the user chooses to send.
   Notarized builds are a later upgrade, not a v1 blocker.
8. Open source: Apache-2.0, complete third-party notices, reproducible build
   instructions, contributor docs, CI for everything that can run on hosted macOS.
9. Rebrand fully: no Valve/Steam marks, no SteamOS licence screens, no Steam
   account requirement.

### Non-goals (v1.0)
- Windows games, Proton, DXVK/vkd3d, FEX, DXMT, wmtr, Steam client, shader
  pre-caching, game profiles, game statistics.
- Steam Remote Play / Moonlight streaming UI.
- Intel Macs (the upstream engine is Apple-silicon-only by construction).
- macOS 14 and older.
- Other distros or desktop flavours (Kubuntu/Xubuntu) in v1.
- Live migration, snapshots, multiple VMs, nested virtualization.
- Hosting a full prebuilt desktop image. v1 hosts only a minimal Ubuntu Base
  image, built reproducibly in CI; the desktop is installed on first boot.
- Running Docker, Lima or any Linux toolchain on the end user's Mac.

### Anti-goals
- A "VM that feels like a VM": unaccelerated compositing, manual networking,
  copy/paste that does not work, tiny fixed disk.
- Shipping dead Steam code paths in the UI.
- Hiding Gatekeeper warnings or calling a preview build notarized.
- Implying Canonical or Valve endorsement.
- Fork drift: diverging from upstream in ways that make future security fixes
  impossible to merge.

---

## 4. Constraints and external prerequisites

- **Hardware/OS:** Apple silicon, macOS 15+. KosmicKrisp additionally needs
  macOS 26. Hypervisor.framework must be available (not inside a macOS VM).
- **Toolchain (inherited):** Xcode 26+, Homebrew, rustup, OrbStack/Docker with
  arm64 + privileged containers; ~150 GB free during builds.
- **Build-only tools:** Docker/OrbStack (Lima optional) are used by maintainers
  and CI to produce the hosted base image and the release. The shipped app must
  not require Docker, Lima or any Linux tool on the user's Mac.
- **Apple Developer ID: deferred.** v1 ships ad-hoc signed (`codesign -s -`)
  builds with the Hypervisor entitlement, which run locally and can be
  distributed with documented Gatekeeper steps. Notarization is the later
  production upgrade once the owner enrolls (Apple requires identity
  verification and ~$99/year; not creatable by the agent).
- **GitHub:** push access to `arafsk/MunnaOS-Desktop`; GitHub Actions for CI and
  Releases; a Sparkle appcast location (GitHub Pages or Releases).
- **Network:** end users download the base image (~300–500 MB) plus Ubuntu
  desktop packages on first boot (~2–4 GB); the app must handle failure/retry.
- **Ubuntu trademark policy:** the product name must not be "Ubuntu"; the app may
  describe itself as running Ubuntu. The guest keeps stock Ubuntu branding.
- **Upstream licence:** Apache-2.0 with per-component exceptions; derivative work
  must retain `LICENSE`, `NOTICE`, and the GPL/MIT/LGPL notices for patches.

---

## 5. Approaches considered

**A. Prune the fork in place — chosen.** Start from steamac, delete the SteamOS
product layer, keep the engine, rebrand. Fastest route to a GPU-accelerated
desktop; inherits proven patches; largest code-cleanup debt.

**B. New app, reused engine.** Cleaner product code, but re-implements window,
input, audio, installer and disk UI, and still owns the engine build. Slower to
first boot, no functional gain for v1. Rejected by the owner in favour of A.

**C. QEMU/UTM base.** Native qcow2 and mainstream VM stack, but no Venus/3D for
Linux guests on macOS in standard builds; integration weaker; product identity
thin. Rejected.

Why A is defensible despite the debt: the engine is the valuable, risky part;
the SteamOS product layer is mostly deletable; and a fork keeps upstream diffs
reviewable while the project matures.

---

## 6. Product definition

### 6.1 App surfaces
- **Main window:** the Ubuntu display, with the existing Metal renderer,
  resolution-follows-window behaviour, boot overlay, and menu bar.
- **Install assistant** (first launch, no disk): disk location, virtual disk
  size, user name, password, hostname, time zone/locale; progress UI for the
  base-image download and the first-boot desktop install; licence/notice screen.
  The Ubuntu release is pinned (26.04 LTS), not chosen in the UI.
- **Settings:** General, Display, Mouse, Controller, Sound, Advanced. Gaming,
  Shaders, Streaming tabs are removed in v1 (code deleted, not hidden).
- **Disk management:** grow (VM stopped, or queued and applied at shutdown) and
  compact/reclaim space (guest `fstrim`, host hole punching).
- **Reset system (keep files):** rebuild the root partition from the base image,
  keep `/home`, reinstall the desktop.
- **Help:** Report a Problem (local bundle, opt-in upload/link to GitHub
  issue), About with upstream attribution.

### 6.2 First run
1. App checks Hypervisor support, disk space, macOS version.
2. User picks where the disk lives (default `~/Library/Application Support/MunnaOS/Disks/`).
3. User picks virtual capacity (default 96 GiB: 32 GiB system + 64 GiB home;
   growable to 2 TiB) and enters user name/password/hostname.
4. App downloads the pinned minimal Ubuntu Base disk image (~300–500 MB,
   SHA256-verified, built by project CI from the official Ubuntu Base tarball)
   and writes a sparse GPT disk: fixed root partition + growable home.
5. First guest boot resizes the root filesystem, installs the Ubuntu desktop
   metapackage from the official archive (progress shown in the app), creates
   the user, sets hostname/locale/time zone/keyboard, and reboots into GDM.
6. Subsequent launches boot straight to the desktop. "Reset system" rebuilds the
   root partition from the base image and keeps `/home`.

### 6.3 Day-to-day
- Window resize changes guest resolution; Retina supported.
- Mac keyboard shortcuts pass through per existing keymap; Cmd is a modifier
  choice (existing setting).
- Clipboard is bidirectional (text, images).
- Shared folder appears in the guest via virtio-fs (`macshare`).
- Audio in/out through virtio-snd + PipeWire.
- Suspend/resume from the app menu; guest sleep works through the inherited
  agent path.
- App updates through Sparkle; Ubuntu updates through Ubuntu's own update
  manager/apt inside the guest.

---

## 7. Architecture

```
MunnaOS Desktop.app (Swift/AppKit, forked launcher)
  ├─ window, input, audio, clipboard, shared folder, suspend, disk UI, updates
  ├─ libkrun (forked) ── Hypervisor.framework
  │    ├─ virtio-gpu ── virglrenderer (Venus) ── MoltenVK | KosmicKrisp ── Metal
  │    ├─ virtio-net (gvproxy), virtio-snd (CoreAudio), virtio-fs (shared folder)
  │    └─ virtio-blk: sparse raw disk (munnaos.img)
  └─ guest: Ubuntu 26.04 LTS (ext4 root + ext4 home) + MunnaOS integration
       ├─ patched Linux kernel (host-provided, built with steamac's config/patches)
       ├─ minimal initramfs (busybox): mount root, resize, switch_root
       ├─ Mesa Venus ICD / zink GL stack (reused from guest/mesa)
       └─ munnaos guest agent (forked progress-agent): boot progress, clipboard,
          suspend, time zone, provisioning, desktop-install progress;
          Steam/game collectors removed
```

### 7.1 Reuse matrix

| Area | Decision |
|---|---|
| `host/libkrun` | Keep as-is (disk API already raw + resize). |
| `host/virglrenderer`, `host/moltenvk`, `host/kosmickrisp`, `host/libepoxy` | Keep; still the GPU path. |
| `host/dxmt`, `wmtr/` | Delete (Windows gaming only). |
| `host/shader-store`, `guest/fossilize` | Delete (Steam shader pre-caching). |
| `host/vrhost`, `guest/vr`, `services/game-stats` | Delete. |
| `host/launcher` | Keep and prune: remove Steam/SteamOS/game files; rebrand. |
| `guest/kernel` | Keep; extend config for Ubuntu/systemd/desktop/snap; keep patches. |
| `guest/mesa` | Keep aarch64 Venus + zink; drop x86/FEX output. |
| `guest/progress-agent` | Keep core (progress, clipboard, sleep, provisioning); strip Steam/game modules. |
| `guest/initramfs` | Rewrite the boot logic; keep busybox/static-tool pattern. |
| `guest/layer` | Replace with a compact Ubuntu integration set (systemd units, agent, config), baked into the base image; no read-only `/usr` overlay. |
| `scripts/`, `docker/` | Adapt: Ubuntu base-image step instead of Valve RAUC; keep disk/initramfs/check steps. |
| `docs/`, `manual/` | Rewrite for MunnaOS/Ubuntu; keep architecture detail where still true. |

### 7.2 Naming and identity (visible and persisted)
- Product: **MunnaOS Desktop** (`MunnaOS Desktop.app`)
- Bundle id: `com.arafsk.munnaos`
- Binary: `munnaos-vm`; CLI options keep steamac's shape with `munnaos-` names.
- Disk: `munnaos.img`; base image asset: `munnaos-base-26.04.img.zst`.
- Logs: `~/Library/Logs/com.arafsk.munnaos/`
- Support dir: `~/Library/Application Support/MunnaOS/`
- Environment prefix: `MUNNAOS_*`; guest paths: `/opt/munnaos`, `/usr/lib/munnaos`.
- Swift module/target may remain `steamac-vm` for v1 to minimise churn; rename in
  a follow-up mechanical pass. (Call.)

---

## 8. Guest OS design

### 8.1 Ubuntu base image and first-boot desktop
- Baseline: **Ubuntu 26.04 LTS**, pinned in `scripts/config.env` (official
  Ubuntu Base arm64 tarball URL + SHA256). One release in v1; no version picker.
- Project CI builds a **minimal base disk image** (~300–500 MB compressed) in a
  privileged arm64 Docker container: Ubuntu Base + MunnaOS integration files on
  a single ext4 root filesystem. The image is reproducible
  (`SOURCE_DATE_EPOCH`, recorded package list) and published as a GitHub Release
  asset with a SHA256; the app verifies it before writing.
- The desktop is installed **inside the guest on first boot** from the official
  Ubuntu archive: `ubuntu-desktop` (GNOME, GDM, PipeWire, NetworkManager),
  non-interactive, with retries and visible progress. This keeps the hosted
  artifact small and legally simple (unmodified Ubuntu Base + official packages).
- snapd is part of stock Ubuntu and must work (Firefox is a snap): kernel config
  includes loop devices, squashfs, AppArmor, namespaces and nf_tables. No
  third-party apt repositories in v1.
- Integration files (`/opt/munnaos/*`, systemd units `munnaos-agent`,
  `munnaos-firstboot`, `munnaos-shared-folder`, Vulkan ICD JSON, EGL vendor
  JSON, udev rules) are baked into the base image. Ubuntu's own Mesa remains as
  fallback; the Venus stack lives in a private prefix selected by ICD/EGL vendor
  files.
- Maintainers use Docker/OrbStack (Lima optional) only to build and test this
  image. The shipped app never requires Docker, Lima or a Linux toolchain on
  the user's Mac.
- Build time target: < 20 min on an M-series Mac with a warm Docker cache.

### 8.2 Disk
- GPT with two partitions: `root` (ext4, 32 GiB fixed) and `home` (ext4, rest of
  the disk, last partition). `/home` survives a system reset.
- Host creates a sparse file and writes GPT (`GPT.swift`); the guest owns
  filesystem growth.
- **Growth:** `DiskGrower` extends the image and the last (`home`) partition;
  the guest grows ext4 on next boot (`e2fsck -f` when needed + `resize2fs`).
  Root stays fixed so the system can be rebuilt independently of user data.
- **Compaction:** guest `fstrim`, host hole punching/tail truncation
  (`DiskCompact`), as in steamac.
- **Reset system, keep files:** rebuild the root partition from the base image
  and re-run the first-boot desktop install; home is untouched. Available with
  an explicit confirmation.
- **Why not qcow2:** libkrun exposes raw block devices only. Sparse raw +
  grow/compact gives the same user-visible behaviour without a new block layer.
- Minimum 48 GiB total (32 root + 16 home); default 96 GiB (32 + 64);
  growable to 2 TiB.

### 8.3 Boot
- libkrun boots a host-provided arm64 `Image` + initramfs (unchanged mechanism).
- New initramfs (busybox + static e2fsprogs, reusing steamac's static-tool build):
  1. discover `munnaos.img` (`/dev/vda`), wait for `root` and `home`;
  2. `resize2fs` root when the partition is larger than its filesystem
     (first boot and after reset);
  3. mount root read-write, mount home, mount `/proc`, `/sys`, `/dev`;
  4. apply cmdline knobs: `munnaos.tz=`, `munnaos.locale=`, `munnaos.keymap=`,
     `munnaos.provision=1`, `munnaos.config=1`, `munnaos.reset=1`;
  5. `switch_root` to `/sbin/init`.
- No A/B, no RAUC, no partsets, no `/usr` overlay, no SteamOS `os-release`
  rewrite. Failures fall through to a recovery shell on the console with a clear
  message rather than silent rollback.
- First boot: `munnaos-firstboot.service` consumes the config payload, installs
  `ubuntu-desktop` if missing (progress reported through the agent), creates the
  user, sets password/hostname/locale/time zone, enables GDM autologin (opt-out
  in settings), then disables itself. The same unit runs after a reset.

### 8.4 Kernel
- Start from steamac's kernel recipe (Linux 7.x, pinned, patches applied, all
  drivers built in) because it already contains the Apple-silicon-critical
  virtio-gpu blob-alignment patch and the TSO series (TSO unused without FEX but
  harmless).
- Add/verify config for Ubuntu userspace: cgroups v2, namespaces/user
  namespaces, seccomp, nf_tables/iptables, virtio-fs, virtio-snd, ALSA, HID,
  uhid, input, DRM virtio-gpu, and the snap requirements (loop devices, squashfs,
  AppArmor). Btrfs and zram stay off.
- Kernel updates are tied to app releases in v1 (host-provided kernel). The guest
  does not run its own bootloader. Documented limitation; a later version can
  `kexec` the Ubuntu kernel from `/boot` or extract it at launch.

### 8.5 Graphics
- Host: keep MoltenVK (macOS 15+) and KosmicKrisp (macOS 26+, default there) and
  the existing "two drivers" setting.
- Guest: first spike tries Ubuntu 26.04's stock `mesa-vulkan-drivers` Venus; if it
  is missing, too old, or lacks needed features, install steamac's patched Venus
  ICD + zink GL stack from `guest/mesa` into the private prefix. The spike
  decides, not the plan.
- Expected desktop path: GNOME → EGL/GLES → zink → Venus → virglrenderer →
  MoltenVK/KosmicKrisp → Metal.
- GDM/GNOME owns the virtio-gpu DRM device directly; no gamescope. Cursor and
  focus come from GNOME, not the Steam/gamescope paths, so the wmtr cursor
  overlay and gamescope focus plumbing are removed.
- Clipboard: prefer Wayland `ext-data-control` if the pinned GNOME provides it;
  otherwise v1 falls back to XWayland-only clipboard and documents it. The
  spike decides whether a small GNOME Shell extension is needed.
- Fallback: llvmpipe software rendering must still boot to a usable desktop
  (slow), so installation is never blocked by a GPU failure.

### 8.6 Guest integration and updates
- Integration lives in normal filesystem paths plus a small version marker, not
  an overlay, because Ubuntu's `/usr` must stay writable for `apt`.
- App updates that change guest integration ship a signed `munnaos-integration`
  payload; the agent applies it on next boot (atomic staging + rename) and
  records the version. OS-level changes require rebuilding the image; v1
  documents this rather than pretending seamless upgrade.
- Ubuntu point releases and security updates come from Ubuntu's archive inside
  the guest. Release upgrades (26.04 → next LTS) are out of scope for v1; the app
  warns if attempted and the design is revisited after 26.04's successor ships.

---

## 9. Host app changes

### Keep (with small edits)
- VM lifecycle, window/presenter, display modes, EDID, Retina, stall diagnostics.
- Input: keyboard layouts, mouse modes, controller forwarding, rumble.
- Audio, clipboard, shared folder, suspend, memory reclaim, network detection.
- Disk creation/lock/grow/compact/CLI; GPT; ext4 probe (adapt layout checks).
- Settings framework; General/Display/Mouse/Controller/Sound/Advanced tabs.
- Crash/report bundle generation (repoint paths, remove Steam collectors).
- Sparkle updater, update check UI, app menu, About.
- Progress overlay/pill (rebranded), boot backdrop wordmark (new asset).
- Self-tests and dev CLI (adapted names).

### Remove
- SteamOS licence flow, Valve image download/verification, RAUC parsing.
- Steam client branch selection, QR sign-in, Game Mode/Desktop Mode toggle.
- Game profiles, game stats/reporting, shader cache UI, per-game launch options.
- DXMT/wmtr plumbing and D3D11 host executor.
- Remote Play/Moonlight streaming UI and packet code.
- Steam strings/assets/icons/screenshots; Valve CA certificate.

### Add
- Ubuntu base-image download + verification, and first-boot desktop-install
  progress.
- First-boot config collection (user/password/hostname/locale/time zone/keyboard).
- "Reset system, keep files" flow with rebuild of the root partition.
- Canonical trademark/notice screen and third-party licence viewer updates.
- "Grow disk" wording adapted to home-partition growth.
- Guest integration update plumbing.
- Settings for autologin and reset.

---

## 10. Build pipeline

- Keep `build.sh` shape: `host` and `guest` targets, plus `dxmt` removed.
- Host steps unchanged: moltenvk, kosmickrisp (macOS 26+), libepoxy, virglrenderer,
  libkrun, launcher.
- Guest steps: kernel → Ubuntu base image (CI/Docker) → integration → initramfs
  → disk → check. The app consumes the published base image; it never builds it.
- Replace `scripts/config.env` Valve pins with Ubuntu pins (release 26.04, base
  tarball URL/SHA256, archive snapshot date) and MunnaOS versions.
- Replace `scripts/steps/10-rootfs.sh` + `20-initramfs.sh` + `30-layer.sh` +
  `40-disk.sh` with `10-ubuntu-base.sh`, `20-initramfs.sh`,
  `30-integration.sh`, `40-disk.sh`, `50-check.sh`.
- Keep the artifact-receipt system (`guest-artifacts.py`) so stale guest artifacts
  cannot be bundled.
- `run.sh` becomes `./run.sh` with `munnaos-vm` and `munnaos.img`.
- Reproducibility: pin the package snapshot, record package list + hashes, allow
  `SOURCE_DATE_EPOCH`.
- CI: hosted arm64 Ubuntu runners build the base image with privileged Docker;
  hosted macOS runners build/test the app. The full kernel/MoltenVK release build
  needs a self-hosted Apple-silicon Mac (documented).

---

## 11. Security, privacy, release

- **Signing:** ad-hoc (`codesign -s -`) with hardened runtime, the Hypervisor
  entitlement and `com.apple.security.cs.disable-library-validation` as upstream
  requires. Builds are marked **Preview**; the README explains the one-time
  Gatekeeper open. The release script accepts a Developer ID + `notarytool`
  profile for notarized builds when available; notarization is not a v1 blocker.
- **Updates:** Sparkle 2 with EdDSA keys; appcast and DMGs on GitHub Releases;
  HTTPS only; no silent install without user action.
- **Integrity:** Ubuntu base tarball pinned and hash-verified; the hosted base
  image verified by SHA256 before writing; package downloads authenticated by
  apt; generated disk manifest hashed; no third-party binaries fetched at
  runtime beyond the pinned sources.
- **Privacy:** no telemetry, no analytics, no automatic uploads. Crash/report
  bundles stay local until the user chooses to attach them to a GitHub issue.
  Document exactly what a report contains.
- **Network:** gvproxy host networking retained; guest gets NAT; no inbound ports
  opened; shared folder is explicit and read/write opt-in.
- **CI:** GitHub-hosted macOS runners run `swift build` and non-VM self-tests +
  shell lint + licence inventory. The full image build needs privileged arm64
  Docker and ~150 GB: document a self-hosted runner for release builds; do not
  pretend hosted CI can produce a release.
- **Release checklist:** clean build, notarization, Gatekeeper check on a fresh
  account, install/upgrade/uninstall test, disk grow/compact/reset test, no
  Steam/Valve strings or assets (`grep` gate), licence inventory matches.

---

## 12. Licensing and trademarks

- Project code: Apache-2.0 (inherited). Keep `LICENSE` and `NOTICE`, add
  "based on FX Steam Launcher by FX GAMES FZ LLC" and the list of removed
  components.
- Kernel patches: GPL-2.0-only → full corresponding source is this public repo.
- Mesa/virglrenderer patches: MIT; DXMT removed, so its LGPL/BSD parts go away
  with the code.
- Valve assets: `docs/media` screenshots and the Valve CA certificate are not
  covered by the project licence and are removed. No Steam marks anywhere.
- Ubuntu: product is "MunnaOS Desktop", not "Ubuntu"; UI copy says "runs Ubuntu
  26.04 LTS". Include Canonical trademark notice. The guest is stock Ubuntu and
  keeps its own branding; the app does not redistribute Canonical images (the
  base image is an unmodified Ubuntu Base filesystem built from official
  packages, served as a build artifact with notices).
- Contributor process: DCO sign-off, CONTRIBUTING, CODE_OF_CONDUCT, SECURITY.md.

---

## 13. Testing

- Unit tests: GPT parsing/growth, option parsing, disk sizing, layout validation.
- CLI self-tests inherited from steamac (pointer, resize, overlay; stream removed).
- Guest smoke: build base image → boot to console → first-boot install → GDM
  appears → screenshot; automated where a self-hosted Mac is available.
- First-boot failure tests: no network, mirror failure mid-install, retry,
  cancellation; reset with existing home data.
- Manual matrix: M1/M2/M3/M4, macOS 15/26, 8/16/32 GB RAM, 64/128 GiB disk,
  fresh install, grow, compact, reset, suspend, shared folder, clipboard, two
  displays, non-US keyboard, snap Firefox.
- Upgrade tests: app update with running VM, guest integration update, Ubuntu
  security updates via apt.

---

## 14. Milestones

- **M0 — Skeleton (week 1):** fork imported, identity rebranded, telemetry
  disabled, branding gate and CI in place, builds green, app launches. The
  SteamOS engine and installer are kept intact (branch `prune-m0-spike` holds an
  early prune attempt); they are **not yet gated**, and the preview is labelled
  as a SteamOS engine preview until M1 removes them.
- **M1 — Boot (weeks 1–3):** Ubuntu base image build, new initramfs, kernel
  config, boots to a console and then to GDM with llvmpipe; the SteamOS install
  and product paths are deleted as the Ubuntu path replaces them.
- **M2 — Acceleration (weeks 3–5):** Venus/zink spike; accelerated GNOME,
  resize, audio, input, clipboard, shared folder.
- **M3 — Product (weeks 5–8):** install assistant, first-boot desktop install
  progress, reset flow, disk grow/compact UI, settings cleanup, branding,
  notices.
- **M4 — Production (weeks 8–12):** signing/notarization, Sparkle, CI, docs,
  security review, licence audit, upgrade paths, bugfixes.
- **v1.0:** public repo, tagged release, DMG, website/README, support policy.

Timeline assumes one experienced developer full-time; double it for part-time.

---

## 15. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Ubuntu stock Mesa lacks usable Venus on arm64 | No acceleration | Week-1 spike; fall back to steamac's patched Venus/zink in a private prefix; llvmpipe as last resort |
| First-boot desktop install fails (network, mirror, disk) | Installation never completes | Retries, mirror fallback, resumable apt, clear progress, reset path; preinstalled fast-path image later |
| Stock/patched kernel lacks a subsystem Ubuntu/snap needs | Guest fails to boot or apps missing | Diff steamac's config against Ubuntu's `linux-image-generic` config; boot-test early |
| GNOME does not own virtio-gpu cleanly (formats, cursor, hotplug) | Black screen or no acceleration | M1 llvmpipe boot first; test scanout/modifiers; keep the gamescope path as a fallback design |
| GNOME clipboard protocol absent | Clipboard partially works | Pin 26.04 (newest Mutter); ext-data-control spike; XWayland fallback documented; Shell extension only if needed |
| SteamOS-specific assumptions leak into launcher | Crashes or confusing UI | Systematic audit of strings, paths, defaults; grep gate in CI |
| Full build impossible on hosted CI | Slow/unsafe releases | Self-hosted runner; documented manual release; receipts prevent stale bundles |
| Ubuntu trademark misuse | Legal takedown | Naming/notice rules above; review before release |
| Upstream divergence | Cannot merge fixes | Keep engine files close to upstream; isolate MunnaOS-specific code in few files; document sync procedure |
| No Apple Developer account | Cannot ship production | Owner enrolls; ad-hoc previews meanwhile |

---

## 16. Decisions and remaining prerequisites

Resolved with the owner (2026-12-12):

1. **Install model:** hosted minimal Ubuntu Base image + first-boot desktop
   install (option A). Docker/Lima are build-time tools only, never runtime
   dependencies for users.
2. **Acceleration gates 1.0:** yes; llvmpipe is a fallback, not the release
   experience.
3. **Baseline:** Ubuntu 26.04 LTS, one pinned release.
4. **Reset keeping files:** yes; separate `/home` partition and a rebuild of root.
5. **Name/repo:** MunnaOS Desktop, public repo, Apache-2.0.
6. **Signing:** ad-hoc local signing for v1; Apple Developer ID/notarization is
   deferred (not a blocker). Gatekeeper steps documented.

Remaining external prerequisites:

- Sparkle EdDSA key pair (generate once; public key ships in the app).
- GitHub release runner for full builds (self-hosted Apple-silicon Mac), and an
  arm64 runner for the base image.
- Optional later: Apple Developer Program membership (Appendix A).

---

## 17. Left to the builder

- Exact Ubuntu package set and whether `ubuntu-desktop` or
  `ubuntu-desktop-minimal` is the right first-boot target for 26.04.
- Whether to keep the Swift target name `steamac-vm` in v1 (recommended) or
  rename immediately.
- Static busybox/e2fsprogs build details and initramfs size.
- Precise kernel config diff and patch set.
- Venus strategy after the spike (stock vs patched).
- Base-image build details (Dockerfile, package snapshot, compression).
- CI runner topology and release automation details.

---

## Appendix A — Apple Developer ID (deferred, optional)

1. Sign in at <https://developer.apple.com/programs/enroll> with your Apple ID.
2. Enroll as an Individual (or Organization with a D-U-N-S number), accept the
   agreements, pay the annual fee.
3. Wait for approval (usually 24–48 hours).
4. In Xcode → Settings → Accounts, add the team, then Manage Certificates → “+”
   → **Developer ID Application**.
5. Create a notarization credential: an app-specific password (Apple ID) or an
   App Store Connect API key, stored in a local keychain profile:
   `xcrun notarytool store-credentials munnaos-notary ...`.
6. Put the Team ID in the build config and the keychain profile name in the
   release script. Secrets never go in the repo.

v1 skips all of this: `codesign -s -` (ad-hoc) with the Hypervisor entitlement
is enough to run locally, and distributed builds are labelled preview with
documented Gatekeeper steps. Enroll only if/when notarized distribution becomes
a goal.
