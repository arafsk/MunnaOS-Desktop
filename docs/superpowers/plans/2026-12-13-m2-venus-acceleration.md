# M2 — Venus Acceleration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make GNOME run on the Mac's GPU through virglrenderer/Venus on Metal instead of llvmpipe, without regressing the M1 console/GDM boot.

**Architecture:** The host stack (libkrun → virglrenderer Venus → MoltenVK/KosmicKrisp → Metal) already exists. The guest needs a Vulkan ICD and a GL path that uses it. First try stock Ubuntu 26.04 Mesa (`mesa-vulkan-drivers`, zink); if its Venus is missing or unusable, install steamac's patched Venus/zink into `/opt/munnaos/mesa` and select it with ICD/EGL vendor files. A guest diagnostic unit reports `/dev/dri`, Vulkan devices and the GL renderer to the console so a host test can assert acceleration.

**Tech Stack:** Ubuntu 26.04 Mesa 26.0.x, Vulkan loader/Venus, zink, systemd `environment.d`, libkrun/virglrenderer, MoltenVK, Swift/AppKit launcher, bash tests.

**Spec:** `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md` (§8.5 Graphics)

## Global Constraints

- Ubuntu 26.04.1 guest; no SteamOS/Valve components in the shipped path.
- Host drivers: MoltenVK (all Macs) and KosmicKrisp (macOS 26+); MoltenVK is the M2 gate.
- The guest **must still boot to GDM with llvmpipe** when Venus is unavailable; acceleration is an upgrade, not a boot dependency.
- No Docker/Lima at app runtime; packages are baked into the image by the build.
- Every task ends with a runnable verification; M1 tests (`ubuntu-boot`, `ubuntu-gdm`, branding, image, kernel-config) stay green.

## Review Focus

- **Silent software fallback:** a misspelled env var or ICD path leaves GNOME on llvmpipe while tests pass. Assert the renderer string, not just "GDM started".
- **GDM environment:** `MESA_LOADER_DRIVER_OVERRIDE`/ICD variables must reach the greeter and the user session, not only a root shell.
- **Mixed Mesa:** installing a private patched Mesa over Ubuntu's can break EGL/GBM and leave GDM black. Keep Ubuntu's stack intact and select ours via vendor/ICD files.
- **Host driver mismatch:** MoltenVK and KosmicKrisp expose different Venus caps; a pipeline that works on one may fail on the other. Test the default and document the second.
- **Regression to M1:** an accelerated GNOME must not break console boot, first boot, or the recovery shell.

---

### Task 1: Add Vulkan tooling and a GPU diagnostic report

**Files:**
- Modify: `scripts/steps/11-ubuntu-desktop.sh` (`UBUNTU_PACKAGES` adds `mesa-vulkan-drivers vulkan-tools mesa-utils mesa-utils-extra`)
- Create: `guest/integration/usr/local/sbin/munnaos-gpu-report`
- Create: `guest/integration/etc/systemd/system/munnaos-gpu-report.service`
- Create symlink: `guest/integration/etc/systemd/system/graphical.target.wants/munnaos-gpu-report.service`
- Test: `tests/ubuntu-image.sh`, `scripts/test/ubuntu-venus.sh`

**Interfaces:**
- Produces console lines prefixed `munnaos-gpu:`:
  - `munnaos-gpu: dri <names>`
  - `munnaos-gpu: vulkan <deviceName> | <driverName>` (one per device)
  - `munnaos-gpu: gl <renderer>` (best effort; `eglinfo` surfaceless)
- Produces `scripts/test/ubuntu-venus.sh`, exit 0 only when a Venus device is reported.

- [ ] **Step 1: Write the failing image test**

Extend `tests/ubuntu-image.sh`:

```bash
for p in /usr/bin/vulkaninfo /usr/bin/glxinfo /usr/bin/eglinfo \
         /usr/local/sbin/munnaos-gpu-report \
         /etc/systemd/system/graphical.target.wants/munnaos-gpu-report.service; do
  "$debugfs" -R "stat $p" "$img" >/dev/null 2>&1 || { echo "missing $p"; exit 1; }
done
"$debugfs" -R 'ls /usr/share/vulkan/icd.d' "$img" 2>/dev/null | grep -q virtio \
  || { echo "no virtio ICD"; exit 1; }
```

Run: `bash tests/ubuntu-image.sh` against the current desktop image (`BASE_IMG=work/out/munnaos-desktop.img`) → FAIL (tools/ICD missing).

- [ ] **Step 2: Write the failing Venus test**

`scripts/test/ubuntu-venus.sh` builds the desktop image if missing, creates a disk (root 32/home 8), boots headless with `--log`, waits for the
`munnaos-gpu: vulkan` lines, and fails unless one contains `Venus` (case-insensitive) and `/dev/dri/card0` was reported. On failure, print the collected `munnaos-gpu:` lines and exit 1.

Run: `bash scripts/test/ubuntu-venus.sh` → FAIL (no diagnostic).

- [ ] **Step 3: Add the packages and the report unit**

`munnaos-gpu-report` (POSIX sh):

```sh
#!/bin/sh
log() { echo "munnaos-gpu: $*" > /dev/console; }
log "dri $(ls /dev/dri 2>/dev/null | tr '\n' ' ')"
vulkaninfo --summary 2>/dev/null | awk '/deviceName|driverName/ {print}' | while read -r line; do log "vulkan $line"; done
EGL_PLATFORM=surfaceless eglinfo -B 2>/dev/null | awk -F': ' '/OpenGL renderer|EGL vendor/ {print $2}' | while read -r line; do log "gl $line"; done
```

Service: `Type=oneshot`, `After=graphical.target`, `ExecStartPre=/bin/sleep 5`, `ExecStart=/usr/local/sbin/munnaos-gpu-report`, `RemainAfterExit=yes`; enabled under `graphical.target.wants`.

- [ ] **Step 4: Rebuild and run both tests**

Run: `./scripts/build-image.sh desktop`, then `bash tests/ubuntu-image.sh` (with `BASE_IMG=work/out/munnaos-desktop.img`) and `bash scripts/test/ubuntu-venus.sh`.
Expected: image test PASS; Venus test PASS if stock Mesa provides Venus, otherwise it prints `munnaos-gpu:` lines and FAILs — the input to Task 2.

- [ ] **Step 5: Commit**

```bash
git add scripts/steps/11-ubuntu-desktop.sh guest/integration tests/ubuntu-image.sh scripts/test/ubuntu-venus.sh
git commit -m "feat: report guest GPU devices and Vulkan drivers"
```

---

### Task 2: Decide stock vs patched Venus

**Files:**
- Create: `docs/adr/0001-venus-source.md`
- Modify: `scripts/test/ubuntu-venus.sh` (document the assertion as the gate)
- Test: the Task 1 Venus test.

**Interfaces:**
- Produces an ADR recording the decision, the Mesa version, the reported device/driver strings, and the fallback trigger.

- [ ] **Step 1: Capture the stock result**

Run: `bash scripts/test/ubuntu-venus.sh` and save the `munnaos-gpu:` lines in the ADR.
Expected outcomes: `vulkan Virtio-GPU Venus (Apple M…) | venus` (stock works) or no Vulkan device / llvmpipe (stock fails).

- [ ] **Step 2: Write the ADR**

Record:
- stock Mesa version (from `libgl1-mesa-dri`/`mesa-vulkan-drivers` status),
- the exact device/driver strings,
- decision: **stock** (Task 3) or **patched** (Task 4),
- why, and the fallback trigger (a kernel/Mesa update that removes the ICD).

- [ ] **Step 3: Commit**

```bash
git add docs/adr/0001-venus-source.md
git commit -m "docs: record the Venus source decision"
```

---

### Task 3: Use stock Venus and zink for GNOME (if Task 2 chose stock)

**Files:**
- Create: `guest/integration/etc/environment.d/90-munnaos-gpu.conf`
- Modify: `guest/integration/etc/gdm3/custom.conf` (ensure Wayland)
- Test: `scripts/test/ubuntu-venus.sh`, `scripts/test/ubuntu-gdm.sh`

**Interfaces:**
- Produces `MESA_LOADER_DRIVER_OVERRIDE=zink` (and `VK_ICD_FILENAMES` only if auto-selection fails) for greeter and user sessions; the report's `gl` line shows a zink/Venus renderer.

- [ ] **Step 1: Add the environment file**

```ini
MESA_LOADER_DRIVER_OVERRIDE=zink
```

If `vulkaninfo` enumerates Venus but GDM still uses llvmpipe, add `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/virtio_icd.aarch64.json` (exact filename from Task 1) and record why in the ADR.

- [ ] **Step 2: Verify the sessions**

Rebuild the desktop image; boot; run `ubuntu-venus.sh` and `ubuntu-gdm.sh`.
Expected: Venus test PASS; GDM still reaches the greeter. The `gl` line names zink (not `llvmpipe`).

- [ ] **Step 3: Commit**

```bash
git add guest/integration/etc/environment.d guest/integration/etc/gdm3/custom.conf
git commit -m "feat: run GNOME on zink over Venus"
```

---

### Task 4: Install steamac's patched Venus/zink (if Task 2 chose patched)

**Files:**
- Modify: `guest/mesa/build.sh` (Ubuntu mode: aarch64 only, verify against the Ubuntu image)
- Create: `guest/mesa/install-ubuntu.sh` (prefix `/opt/munnaos/mesa`, ICD + EGL vendor JSON)
- Modify: `scripts/steps/11-ubuntu-desktop.sh` (run the install into the image)
- Create: `guest/integration/etc/environment.d/90-munnaos-gpu.conf` (private ICD/EGL paths)
- Test: `scripts/test/ubuntu-venus.sh`

**Interfaces:**
- `install-ubuntu.sh <mesa-tree> <rootfs-tree>` copies the aarch64 Venus ICD and zink GL stack to `/opt/munnaos/mesa/{lib,share}` and writes:
  - `/usr/share/vulkan/icd.d/munnaos_venus.aarch64.json` → `/opt/munnaos/mesa/lib/libvulkan_virtio.so`
  - `/usr/share/glvnd/egl_vendor.d/90-munnaos.json` → `/opt/munnaos/mesa/lib/libEGL_mesa.so`
- The Ubuntu Mesa remains installed as the fallback; no file under `/usr/lib/aarch64-linux-gnu` is replaced.

- [ ] **Step 1: Adapt the Mesa build**

Add a step that builds only `aarch64` (no x86/FEX, no fault reporter) and verifies the tree against `work/out/munnaos-desktop.img` instead of the SteamOS rootfs. The existing `guest/mesa/versions.env` and patches stay pinned.

- [ ] **Step 2: Install into the image**

Run the installer from `11-ubuntu-desktop.sh` after `ubuntu-desktop-minimal` and before `mke2fs -d`. It must fail the build if the ICD or EGL JSON is missing.

- [ ] **Step 3: Verify**

Rebuild the desktop image; `ubuntu-venus.sh` must report the patched driver (the MISMATCH/version string identifies it) and GDM must still reach the greeter. Re-run `ubuntu-boot.sh` (base flavour) to prove the fallback path is untouched.

- [ ] **Step 4: Commit**

```bash
git add guest/mesa guest/integration scripts/steps/11-ubuntu-desktop.sh
git commit -m "feat: use the patched Venus/zink stack on Ubuntu"
```

---

### Task 5: Host driver matrix (MoltenVK, then KosmicKrisp)

**Files:**
- Modify: `README.md` (M2 driver status)
- Test: `scripts/test/ubuntu-venus.sh` with `VKR_VULKAN_DRIVER` / Settings.

**Interfaces:**
- Produces a recorded result for MoltenVK (gate) and KosmicKrisp (macOS 26+, best effort).

- [ ] **Step 1: MoltenVK gate**

Boot the desktop image with the default driver; `ubuntu-venus.sh` PASS is the M2 gate.

- [ ] **Step 2: KosmicKrisp**

On macOS 26+, build `host/kosmickrisp` (`host/kosmickrisp/build.sh`), launch the app with the driver selected, and repeat the report. If it fails, document the failing line and leave MoltenVK as the default; do not block M2.

- [ ] **Step 3: Commit**

```bash
git add README.md
git commit -m "docs: record the M2 host driver results"
```

---

### Task 6: Guard the software fallback and regressions

**Files:**
- Test: `scripts/test/ubuntu-gdm.sh` (existing), `scripts/test/ubuntu-boot.sh` (existing)
- Modify: `guest/integration/usr/local/sbin/munnaos-gpu-report` (report `gl llvmpipe` explicitly)

**Interfaces:**
- Produces evidence that a boot with no Venus still reaches GDM on llvmpipe (M1 behaviour).

- [ ] **Step 1: Force software mode**

Boot with `MESA_LOADER_DRIVER_OVERRIDE=` (empty) via a temporary `--cmdline` or a copy of the image with the environment file renamed; the report must say `gl llvmpipe` and GDM must still reach the greeter. Record the command in the test header.

- [ ] **Step 2: Run the M1 suite**

Run: `ubuntu-boot.sh`, `ubuntu-gdm.sh`, `ubuntu-boot-negative.sh`, `tests/branding.sh`.
Expected: all PASS.

- [ ] **Step 3: Commit**

```bash
git add guest/integration scripts/test
git commit -m "test: cover the software-rendering fallback"
```

---

### Task 7: Performance sanity and documentation

**Files:**
- Modify: `README.md`, `manual/ubuntu.md`
- Test: manual app run + `scripts/test/ubuntu-venus.sh`.

**Interfaces:**
- Produces a short M2 status: renderer strings, driver, known limits, how to switch to software.

- [ ] **Step 1: Capture numbers**

Record from the guest report and a manual session: `vulkaninfo` device/driver, `gl` renderer, GNOME responsiveness (window drag, video), and llvmpipe vs Venus on the same actions. No hard FPS gate.

- [ ] **Step 2: Document**

README: "M2 — accelerated desktop on Venus (MoltenVK; KosmicKrisp optional)"; fallback instructions; known limits (first-use shader compile stutter, unsupported D3D12 features out of scope).

- [ ] **Step 3: Run the full suite and commit**

```bash
git add README.md manual/ubuntu.md
git commit -m "docs: M2 acceleration status and limits"
```

---

## Self-Review

- **Spec coverage:** §8.5 (stock-vs-patched decision, zink/Venus path, llvmpipe fallback), §3.1 (accelerated desktop), §8.4 (kernel unchanged), §9 (no SteamOS). M3 installer/reset and M4 signing stay out.
- **Step scan:** every task has a failing test first (image assertions, Venus report, ADR capture, renderer string) and a runnable verification; the conditional branch is explicit.
- **Type consistency:** the `munnaos-gpu:` line contract is defined once in Task 1 and consumed by Tasks 2–6; the private prefix `/opt/munnaos/mesa` is used consistently.
- **Review Focus:** silent llvmpipe → renderer assertions; GDM env → `environment.d`; mixed Mesa → private prefix with vendor/ICD files; host mismatch → Task 5; M1 regression → Task 6.
- **Proportion:** the plan carries paths, package names, env keys and tests; implementations (Mesa build flags) stay with the builder.
