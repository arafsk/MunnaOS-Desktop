# M3 — In-App Installer, First Boot and Reset Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make MunnaOS Desktop install Ubuntu from inside the app, provision the user on first boot, install the desktop with visible progress, and reset the system while keeping `/home`.

**Architecture:** The app downloads a small, reproducibly built base image (~100–200 MB zstd) from the project's GitHub release, writes a sparse GPT disk, attaches a transient raw config disk with the user's choices, and boots. A guest oneshot rewrites apt to the live Ubuntu archive, installs `ubuntu-desktop-minimal` plus the M2 Venus pieces, creates the user, enables GDM and reboots. Reset rewrites only the root partition from the cached base image, leaving home intact, and re-runs the same first boot.

**Tech Stack:** Swift/AppKit + SwiftUI, URLSession, bundled CZstd, libkrun, Ubuntu 26.04 apt, systemd, bash tests.

**Spec:** `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md` (§6.1–6.2, §8.1–8.3, §9, M3)

## Global Constraints

- Shipping guest: minimal Ubuntu base + first-boot `ubuntu-desktop-minimal`; the 16 GiB dev desktop image stays a test fixture.
- Base image shipped from GitHub Releases with a SHA256 manifest; the app pins the manifest per app version.
- No Docker/Lima at app runtime. Downloads are resumable and verified before use.
- First boot needs network; failures must be visible and retryable, never a silent console.
- Reset keeps the `home` partition and its data; root is rebuilt from the base image.
- M2 acceleration survives: the base image ships the patched Venus ICD and the conditional zink generator; the first-boot install adds `mesa-vulkan-drivers`/`vulkan-tools`.
- Password and locale data live only in a transient config disk, deleted after first boot.
- No Steam/Valve surfaces in the installer or settings.

## Review Focus

- **Long install, weak network:** a 15–25 minute apt install must show progress, survive a mirror error, and leave a retry path; a timeout must not look like a hang.
- **Config replay:** a leftover config disk must not recreate or reset a user on later boots; the installer must be idempotent.
- **Reset data safety:** a reset must never touch `home`; a wrong offset or a re-created GPT destroys user data.
- **Download integrity:** a truncated/poisoned image must fail the hash check before any disk write.
- **Installer UX failure:** closing the window, a full disk, or a failed download must leave no partial disk that looks bootable.
- **M2 regression:** zink/Venus must still work after the first-boot install and after a reset.

---

### Task 1: Make the base image the shipping image

**Files:**
- Modify: `scripts/steps/10-ubuntu-base.sh` (always install the patched ICD; add `jq`; keep the first-boot units)
- Create: `guest/integration/usr/local/sbin/munnaos-desktop-install`
- Create: `guest/integration/etc/systemd/system/munnaos-desktop-install.service`
- Create symlink: `guest/integration/etc/systemd/system/multi-user.target.wants/munnaos-desktop-install.service`
- Modify: `guest/integration/usr/local/sbin/munnaos-firstboot` (consume config; create user)
- Test: `tests/ubuntu-image.sh`, `scripts/test/ubuntu-install.sh`

**Interfaces:**
- Console progress contract: `munnaos-install: <pct> <text>` then `munnaos-install: done`.
- First boot marker: `/var/lib/munnaos/desktop-installed`; config marker `/var/lib/munnaos/firstboot-done`.
- Config disk: `/dev/vdb`, magic `MUNNAOS1`, big-endian UInt32 JSON length, JSON `{user,password,hostname,timezone,keymap,locale,test_marker?}`.

- [ ] **Step 1: Write the failing image assertions**

In `tests/ubuntu-image.sh` require `/usr/local/sbin/munnaos-desktop-install`, its enabled unit, `/usr/bin/jq`, the patched ICD (`99_munnaos_venus.json` + `/opt/munnaos/mesa/lib/libvulkan_virtio.so`) and the generator. Run against the current base image → FAIL.

- [ ] **Step 2: Implement the installer**

`munnaos-desktop-install` (POSIX sh, root):
1. if `/var/lib/munnaos/desktop-installed` exists, exit 0;
2. `munnaos-install: 5 Preparing`;
3. rewrite `/etc/apt/sources.list` to `archive.ubuntu.com` `resolute`, `-updates`, `-security` (remove `sources.list.d`), `apt-get update` (retry 3×);
4. `munnaos-install: 30 Installing desktop`; `DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ubuntu-desktop-minimal mesa-vulkan-drivers vulkan-tools mesa-utils mesa-utils-extra`;
5. `munnaos-install: 80 Configuring`; read the config disk (magic/length via `dd`+`od`, JSON via `jq`), create the user if absent (`useradd -m -s /bin/bash`, `chpasswd`), set hostname/timezone/keymap/locale, write `test_marker` into `/home/<user>/reset-marker` only when that test-only field is present, `systemctl enable gdm`;
6. write the marker, `munnaos-install: done`, `systemctl reboot`.

Service: `Type=oneshot`, `After=network-online.target`, `Wants=network-online.target`, `ConditionPathExists=!/var/lib/munnaos/desktop-installed`, enabled under `multi-user.target.wants`.

- [ ] **Step 3: Parse config in firstboot**

Keep `munnaos-firstboot` for the no-desktop console path; the desktop installer performs user creation on its own so a reset does not need the config disk twice. Both must be idempotent (`id user` before `useradd`).

- [ ] **Step 4: Build and run the slow install test**

`scripts/test/ubuntu-install.sh`: build the base image, create a disk, attach a config disk with `user=munnaos password=munnaos hostname=munnaos timezone=UTC`, boot with network, wait up to 30 min for `munnaos-install: done` and a `gdm-greeter` session; fail with the last 60 lines. This test is slow and runs on a self-hosted Mac, not hosted CI.

- [ ] **Step 5: Commit**

```bash
git add scripts/steps/10-ubuntu-base.sh guest/integration scripts/test/ubuntu-install.sh tests/ubuntu-image.sh
git commit -m "feat: install the Ubuntu desktop on first boot"
```

---

### Task 2: Host config disk writer

**Files:**
- Create: `host/launcher/Sources/steamac-vm/UbuntuConfigDisk.swift`
- Modify: `host/launcher/Sources/steamac-vm/UbuntuDisk.swift` (self-test addition)
- Test: `steamac-vm --selftest-ubuntu-config`

**Interfaces:**
- `UbuntuConfigDisk.write(path:json:[String:String]) throws` → magic + length + UTF-8 JSON.
- `UbuntuConfigDisk.read(path:) throws -> [String:String]` (used by the self-test and tests).

- [ ] **Step 1: Failing self-test**

`--selftest-ubuntu-config` writes a temp disk with `user/password/hostname/timezone`, reads it back with `UbuntuConfigDisk.read`, asserts every field, and rejects a file with a bad magic.

Run: `./work/out/steamac-vm --selftest-ubuntu-config` → FAIL (unknown option).

- [ ] **Step 2: Implement**

Magic `MUNNAOS1`, UInt32 big-endian length, JSON via `JSONSerialization` with sorted keys. Refuse > 1 MiB or missing required fields. `chmod 0600`.

- [ ] **Step 3: Verify and commit**

```bash
git add host/launcher/Sources/steamac-vm/UbuntuConfigDisk.swift host/launcher/Sources/steamac-vm/UbuntuDisk.swift
git commit -m "feat: write the first-boot config disk"
```

---

### Task 3: Image manifest, download and sparse install

**Files:**
- Create: `scripts/release-image.sh` (zstd + SHA256 + `UbuntuImage.json`)
- Create: `host/launcher/Resources/UbuntuImage.json` (pinned; generated per release)
- Create: `host/launcher/Sources/steamac-vm/UbuntuImage.swift`
- Test: `steamac-vm --selftest-ubuntu-image`

**Interfaces:**
- Manifest: `{"release":"26.04.1","url":"https://github.com/…/munnaos-base.img.zst","sha256":"…","bytes":<logical>}`.
- `UbuntuImage.download(manifest:to:progress:) async throws -> URL` (resumable, SHA256).
- `UbuntuImage.write(base:to:rootGiB:homeGiB:progress:) throws` (decompress zstd, skip zero chunks with `lseek`, copy into the root partition).

- [ ] **Step 1: Failing self-test**

`--selftest-ubuntu-image` creates a 16 MiB zstd fixture, installs it into a 1 GiB/1 GiB disk, asserts the bytes and the sparse holes, then corrupts a byte and asserts the hash check fails before writing.

- [ ] **Step 2: Implement download**

URLSession with `Range` resume into `<target>.part`; SHA256 streaming; progress callback; cancel deletes partial on request. Support `file://` for tests.

- [ ] **Step 3: Implement sparse install**

Stream zstd output in 1 MiB blocks via the bundled CZstd target; all-zero blocks advance the output offset without writing. `UbuntuDisk.table` supplies the root offset; `GPT.pwriteAll` for the table, `fsync` after.

- [ ] **Step 4: Verify and commit**

```bash
git add scripts/release-image.sh host/launcher/Resources/UbuntuImage.json host/launcher/Sources/steamac-vm/UbuntuImage.swift
git commit -m "feat: download and write the pinned base image"
```

---

### Task 4: CLI install path and end-to-end gate

**Files:**
- Modify: `host/launcher/Sources/steamac-vm/Options.swift`, `main.swift`
- Create: `scripts/test/ubuntu-install-cli.sh`
- Test: the CLI path plus the slow install test from Task 1.

**Interfaces:**
- `steamac-vm --install-ubuntu PATH --image-manifest FILE --config JSON` creates the disk + config disk, prints progress, exits.
- `--reset-ubuntu PATH --image-manifest FILE` (Task 6 uses the same code).

- [ ] **Step 1: Failing CLI test**

`scripts/test/ubuntu-install-cli.sh` uses `file://` manifest with a small fixture to assert GPT/config creation and exit 0 without booting; then a full boot install (optional, tagged `SLOW=1`).

- [ ] **Step 2: Wire the CLI**

Refuse existing paths without `--force`; delete the config disk after the VM exits in the slow path; print `install: <pct>` lines.

- [ ] **Step 3: Run the slow test once**

`SLOW=1 bash scripts/test/ubuntu-install-cli.sh` → GDM after first boot. Record the wall time in the test output.

- [ ] **Step 4: Commit**

```bash
git add host/launcher/Sources/steamac-vm scripts/test/ubuntu-install-cli.sh
git commit -m "feat: install Ubuntu from the command line"
```

---

### Task 5: Installer window and progress

**Files:**
- Create: `host/launcher/Sources/steamac-vm/InstallWindow.swift`
- Modify: `host/launcher/Sources/steamac-vm/AppBundle.swift` (first run opens it), `main.swift`
- Modify: `SettingsSelfTest.swift` (screenshots)
- Test: `--selftest-settings` screenshots + `tests/branding.sh`.

**Interfaces:**
- Form fields: disk location, home size (8…4096 GiB), user, password, hostname, timezone/keymap/locale defaults from the Mac.
- Progress phases: Download, Check, Write, First boot, Ready; the overlay/pill shows `munnaos-install:` progress after boot.

- [ ] **Step 1: Failing UI self-test**

Extend `SettingsSelfTest` to render the installer at Welcome, Form, Download, First boot and Failure states to PNGs; fail if a screenshot is blank or a Steam string appears.

- [ ] **Step 2: Implement the window**

SwiftUI form + `UbuntuImage` progress; cancel removes partial files; on completion stores the disk path in settings and starts the VM with the config disk attached.

- [ ] **Step 3: Progress parsing**

`Progress.consoleLine` matches `munnaos-install: <pct> <text>` and sets a stage; `done` hides the overlay after GDM is up.

- [ ] **Step 4: Commit**

```bash
git add host/launcher/Sources/steamac-vm
git commit -m "feat: add the in-app installer"
```

---

### Task 6: Reset system, keep files

**Files:**
- Modify: `UbuntuDisk.swift` (`resetRoot(path:baseImage:progress:)`)
- Create: `host/launcher/Sources/steamac-vm/ResetWindow.swift` or a Settings action
- Modify: `SettingsWindow.swift`, `Supervisor.swift`
- Test: `scripts/test/ubuntu-reset.sh`

**Interfaces:**
- `UbuntuDisk.resetRoot` validates `root`/`home`, rewrites only root bytes from the base image, keeps GPT/PARTUUIDs and home untouched, requires the VM stopped.
- UI: "Reset System (keep files)" with typed confirmation.

- [ ] **Step 1: Failing reset test**

`ubuntu-reset.sh`: create+install a disk, record the home partition's first 4 KiB and a marker written by the guest (`/home/munnaos/reset-marker` via the first boot config), run `--reset-ubuntu`, assert the marker survives (boot and read through a diagnostic unit that prints it), root bytes equal the base image, GDM returns.

- [ ] **Step 2: Implement + verify**

Compile, run the test, run the M1/M2 suites.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: reset the system and keep home"
```

---

### Task 7: Settings and menu cleanup

**Files:**
- Modify: `SettingsWindow.swift` (remove Streaming, Games, Shaders tabs and their settings), `Options.swift`, `Window.swift` (menu labels), `Settings.swift`
- Test: `SettingsSelfTest` tab snapshots + a gate assertion.

**Interfaces:**
- Tabs: General, Display, Mouse, Controller, Sound, Advanced only.
- No "Steam", "SteamOS", "Moonlight", "DXMT" in visible settings/help strings.

- [ ] **Step 1: Failing gate/selftest**

Assert the tab titles and grep visible Swift string literals for Steam words; `--selftest-settings` fails if an extra tab appears.

- [ ] **Step 2: Remove the tabs and dead menu items**

Keep engine files; hide/remove product surfaces only. Fix the Settings copy (SSH, shared folder) for Ubuntu.

- [ ] **Step 3: Build, screenshots, commit**

```bash
git add host/launcher
git commit -m "refactor: simplify settings for the Ubuntu desktop"
```

---

### Task 8: Release pipeline and pinned manifest

**Files:**
- Modify: `.github/workflows/base-image.yml` (build Mesa, base, zstd, manifest, release asset)
- Modify: `scripts/release-image.sh`, `host/launcher/build.sh` (copy the manifest into the bundle)
- Test: a local `scripts/release-image.sh` run + manifest hash check.

**Interfaces:**
- Release asset: `munnaos-base-26.04.img.zst` + `UbuntuImage.json`.
- The app bundle contains the manifest; `dist.sh` refuses a missing/dirty manifest.

- [ ] **Step 1: Local release run**

Run the script against the built base image; assert the manifest SHA matches the app's bundled copy.

- [ ] **Step 2: CI**

Build `guest/mesa` (aarch64) before the base, attach both assets on a tag, and keep the artifact for branch builds.

- [ ] **Step 3: Commit**

```bash
git add .github scripts/release-image.sh host/launcher/build.sh host/launcher/Resources
git commit -m "ci: publish the base image and manifest"
```

---

### Task 9: Documentation and full matrix

**Files:**
- Modify: `README.md`, `manual/ubuntu.md`
- Test: the full suite below.

- [ ] **Step 1: Document**

Install flow, first-boot duration/network, reset, manifest pinning, failure recovery, disk location.

- [ ] **Step 2: Run the matrix**

`tests/branding.sh`, `tests/ubuntu-image.sh`, `tests/ubuntu-desktop-image.sh`, `kernel-config.sh`, `ubuntu-boot.sh`, `ubuntu-gdm.sh`, `ubuntu-venus.sh`, `ubuntu-install.sh` (slow), `ubuntu-reset.sh`, `--selftest-*`.

- [ ] **Step 3: Commit and tag**

```bash
git add README.md manual/ubuntu.md
git commit -m "docs: M3 install, first boot and reset"
```

---

## Self-Review

- **Spec coverage:** §6.1 installer, §6.2 first run, §8.1 base + desktop install, §8.2 reset keeps home, §9 settings cleanup, §13 first-boot failure tests. Shared folder/clipboard/suspend are explicitly out of M3 (M3.5/M4).
- **Step scan:** each task starts with a failing test (image assertions, self-tests, slow boot, reset, screenshots) and ends with a runnable verification.
- **Type consistency:** `UbuntuImage.json`, `MUNNAOS1` config format, `munnaos-install:` progress and `resetRoot` are defined once and reused.
- **Review Focus:** long install → Task 1/4 slow tests; config replay → idempotent markers; reset safety → Task 6 structural test; download integrity → Task 3 hash test; UX failure → Task 5 cancel/partial; M2 regression → full matrix.
- **Proportion:** paths, formats, commands and acceptance values are pinned; SwiftUI layout and apt internals are left to the builder.
