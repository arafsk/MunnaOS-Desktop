# M1 — Ubuntu Base Image and Boot Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the SteamOS guest with a locally built Ubuntu 26.04 base image that boots under the existing libkrun engine to a console and then to GDM with software rendering, and delete the SteamOS install path.

**Architecture:** A Docker step builds a minimal ext4 Ubuntu Base image (no loop devices: `mke2fs -d` populates a directory tree). The host writes a GPT disk (fixed root + growable home), copies the base image into the root partition, and boots the existing host-provided kernel plus a new minimal initramfs, which formats/resizes filesystems and `switch_root`s into systemd. A dev "desktop" flavour adds `ubuntu-desktop-minimal` for the GDM check; the shipping first-boot desktop install is M3.

**Tech Stack:** bash, Docker (arm64), ext4/e2fsprogs, systemd, libkrun C API, Swift/AppKit launcher, XCTest-free CLI self-tests.

**Spec:** `docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`

## Global Constraints

- Guest baseline: **Ubuntu 26.04 LTS**, pinned by URL + SHA256 in `scripts/config.env`.
- Disk: GPT, `root` 32 GiB (ext4, fixed) + `home` (ext4, rest, last partition, growable). Host never formats ext4.
- Base image: ext4, 4 GiB, no desktop (shipping); dev desktop flavour may be 16 GiB.
- Kernel: steamac's Linux 7.x recipe with the existing patches; add Ubuntu/snap config only.
- No Valve image, RAUC, A/B slots, partsets, `/usr` overlay or Steam content in the shipped path.
- No Docker, Lima or Linux tool at app runtime.
- Ad-hoc signing; no telemetry.
- Every task ends with a runnable verification; commits follow the repo's existing style.

## Review Focus

- **First boot on a blank home partition:** the guest must format `home`, grow `root`, and reach systemd without manual steps; a wrong GPT offset or missing `mke2fs` is a dead VM.
- **Boot failure without a shell:** a missing `/sbin/init` or mount failure must drop to a labelled recovery console, never a black screen.
- **Stale SteamOS state:** leftover Valve partitions, configs, keys or installer UI must not reach the Ubuntu path.
- **Kernel/userspace mismatch:** Ubuntu needs cgroups v2, namespaces, seccomp, nf_tables and snap's loop/squashfs/AppArmor; a missing symbol surfaces late (GDM or Firefox fails).
- **Host write correctness:** the base image must land at the root partition offset; a partial copy or wrong alignment corrupts the disk silently.

---

### Task 1: Pin Ubuntu 26.04 and build the base image

**Files:**
- Modify: `scripts/config.env` (replace the `STEAMOS_*` block; keep builder/docker pins)
- Create: `scripts/steps/10-ubuntu-base.sh`
- Modify: `scripts/build-image.sh` (step list: `base` replaces `rootfs`)
- Modify: `docker/steamac.disk-builder.Dockerfile` (add `e2fsprogs`, `xz-utils`, `zstd`; drop `desync` when the SteamOS step goes)
- Test: `tests/ubuntu-image.sh`

**Interfaces:**
- Produces: `work/out/munnaos-base.img` (4 GiB ext4), `work/out/munnaos-base.img.sha256`, env `UBUNTU_RELEASE`, `UBUNTU_BASE_URL`, `UBUNTU_BASE_SHA256`, `UBUNTU_SNAPSHOT`, `BASE_IMAGE_GIB`.

- [ ] **Step 1: Write the failing image test**

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
img=${BASE_IMG:-work/out/munnaos-base.img}
[[ -f $img ]] || { echo "missing $img"; exit 1; }
debugfs -R 'cat /etc/os-release' "$img" 2>/dev/null | grep -q '^VERSION_ID="26.04"' || { echo "not 26.04"; exit 1; }
for p in /sbin/init /usr/bin/apt-get /etc/fstab /etc/systemd/system/munnaos-firstboot.service; do
  debugfs -R "stat $p" "$img" >/dev/null 2>&1 || { echo "missing $p"; exit 1; }
done
```

- [ ] **Step 2: Run it to verify it fails**

Run: `bash tests/ubuntu-image.sh`
Expected: `missing work/out/munnaos-base.img`, exit 1.

- [ ] **Step 3: Replace the SteamOS pins**

In `scripts/config.env` set:

```sh
UBUNTU_RELEASE=26.04
UBUNTU_BASE_URL=https://cdimage.ubuntu.com/ubuntu-base/releases/26.04/release/ubuntu-base-26.04-base-arm64.tar.gz
UBUNTU_BASE_SHA256=<resolve from SHA256SUMS at build time and pin here>
UBUNTU_SNAPSHOT=20261001T000000Z
BASE_IMAGE_GIB=4
ROOT_SIZE_GIB=32
```

Resolve the real tarball name and checksum with:
`curl -fsSL https://cdimage.ubuntu.com/ubuntu-base/releases/26.04/release/SHA256SUMS`

- [ ] **Step 4: Implement the base step**

`scripts/steps/10-ubuntu-base.sh` runs in the arm64 builder container and:
1. downloads `$UBUNTU_BASE_URL` to `work/cache/ubuntu/`, verifies `$UBUNTU_BASE_SHA256`;
2. extracts to a staging root, writes `sources.list` pointing at `snapshot.ubuntu.com/ubuntu/$UBUNTU_SNAPSHOT`;
3. copies `guest/integration/` over the staging root;
4. runs `mke2fs -q -t ext4 -d "$STAGE" -L munnaos-root "$OUT" $((BASE_IMAGE_GIB*1024))M`
   (keep the journal: first boot runs `e2fsck -pf` + `resize2fs`);
5. writes `work/out/munnaos-base.img.sha256`.

No loop devices, no `--privileged`. Add step `base` to `scripts/build-image.sh` (`run_in_builder /src/scripts/steps/10-ubuntu-base.sh`).

- [ ] **Step 5: Run the test**

Run: `./scripts/build-image.sh builder base && bash tests/ubuntu-image.sh`
Expected: exit 0. (`debugfs` is on the host via `brew install e2fsprogs`; the plan adds it to README prerequisites.)

- [ ] **Step 6: Commit**

```bash
git add scripts/config.env scripts/build-image.sh scripts/steps/10-ubuntu-base.sh tests/ubuntu-image.sh
git commit -m "feat: build a pinned Ubuntu 26.04 base image"
```

---

### Task 2: Add the MunnaOS guest integration tree

**Files:**
- Create: `guest/integration/etc/fstab`
- Create: `guest/integration/etc/systemd/system/munnaos-firstboot.service`
- Create: `guest/integration/usr/local/sbin/munnaos-firstboot`
- Create: `guest/integration/etc/NetworkManager/conf.d/munnaos.conf`
- Create: `guest/integration/etc/gdm3/custom.conf`
- Create: `guest/integration/etc/hostname`, `etc/hosts`
- Modify: `scripts/steps/10-ubuntu-base.sh` (copy tree; already copied in Task 1 step 4)
- Test: `tests/ubuntu-image.sh` (extend)

**Interfaces:**
- Produces: a first boot with user `munnaos` (password `munnaos` for M1), hostname `munnaos`, GDM enabled, DHCP on `enp0s*`, `/home` mounted from partition 2 via PARTUUID placeholder replaced by the initramfs? No — use `LABEL=home` and `LABEL=munnaos-root`, which survive the host copy.

- [ ] **Step 1: Extend the failing test**

Append to `tests/ubuntu-image.sh`:

```bash
for p in /etc/NetworkManager/conf.d/munnaos.conf /etc/gdm3/custom.conf /usr/local/sbin/munnaos-firstboot; do
  debugfs -R "stat $p" "$img" >/dev/null 2>&1 || { echo "missing $p"; exit 1; }
done
debugfs -R 'cat /etc/fstab' "$img" 2>/dev/null | grep -q 'LABEL=home' || { echo "fstab lacks home"; exit 1; }
debugfs -R 'cat /etc/fstab' "$img" 2>/dev/null | grep -q 'LABEL=munnaos-root' || { echo "fstab lacks root"; exit 1; }
```

Run: `bash tests/ubuntu-image.sh` → FAIL on the first missing path.

- [ ] **Step 2: Write the tree**

- `etc/fstab`:
  ```
  LABEL=munnaos-root /     ext4 defaults,noatime 0 1
  LABEL=home         /home ext4 defaults,noatime 0 2
  ```
- `munnaos-firstboot.service` (oneshot, `ConditionPathExists=!/var/lib/munnaos/firstboot-done`):
  runs `/usr/local/sbin/munnaos-firstboot`, which creates `munnaos` if absent
  (`useradd -m -s /bin/bash munnaos`, `echo 'munnaos:munnaos' | chpasswd`),
  sets the hostname, enables `gdm3`, writes `/var/lib/munnaos/firstboot-done`.
- `NetworkManager/conf.d/munnaos.conf`: `[main] dns=systemd-resolved` and managed=true.
- `gdm3/custom.conf`: Wayland enable, `AutomaticLoginEnable=false` (M3 makes it a choice).

- [ ] **Step 3: Rebuild and test**

Run: `./scripts/build-image.sh base && bash tests/ubuntu-image.sh`
Expected: exit 0.

- [ ] **Step 4: Commit**

```bash
git add guest/integration tests/ubuntu-image.sh
git commit -m "feat: add the Ubuntu guest integration tree"
```

---

### Task 3: Write the Ubuntu GPT disk on the host

**Files:**
- Create: `host/launcher/Sources/steamac-vm/UbuntuDisk.swift`
- Modify: `host/launcher/Sources/steamac-vm/main.swift` (CLI `--create-ubuntu-disk PATH`)
- Modify: `host/launcher/Sources/steamac-vm/Options.swift`
- Test: `host/launcher/Sources/steamac-vm/UbuntuDiskSelfTest.swift` + `--selftest-ubuntu-disk`

**Interfaces:**
- Produces: `UbuntuDisk.create(path:baseImage:rootGiB:homeGiB:) throws`, disk GUID + PARTUUIDs are random; partitions `root` (Linux type `0FC63DAF-8483-4772-8E79-3D69D8477DE4`, 32 GiB) and `home` (same type, rest).

- [ ] **Step 1: Write the failing self-test**

`--selftest-ubuntu-disk` writes a 1 GiB-root/1 GiB-home disk from a 64 MiB dummy base image, then asserts:
`GPT.read` sees two partitions named `root`/`home`, root starts at 1 MiB, home is last, and the base image bytes appear at the root offset.

Run: `./work/out/steamac-vm --selftest-ubuntu-disk`
Expected: FAIL `unknown option --selftest-ubuntu-disk`.

- [ ] **Step 2: Implement `UbuntuDisk.create`**

Use `GPT` (existing) to write the table, `truncate`/`ftruncate` for the sparse file, and a buffered copy of `baseImage` into the root partition offset. Refuse if the base image is larger than the root partition; `fsync` before returning.

- [ ] **Step 3: Run the self-test**

Run: `cd host/launcher && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./build.sh` then
`./work/out/steamac-vm --selftest-ubuntu-disk`
Expected: PASS and a temp disk removed.

- [ ] **Step 4: Commit**

```bash
git add host/launcher/Sources/steamac-vm/UbuntuDisk*.swift host/launcher/Sources/steamac-vm/{Options,main}.swift
git commit -m "feat: write the Ubuntu root+home disk on the host"
```

---

### Task 4: Rewrite the initramfs for Ubuntu

**Files:**
- Modify: `guest/initramfs/init` (replace the SteamOS boot logic)
- Modify: `scripts/steps/20-initramfs.sh` (carry static busybox + e2fsprogs; drop dosfstools/btrfstune)
- Test: `scripts/test/ubuntu-boot.sh`

**Interfaces:**
- Cmdline: `munnaos.root=LABEL=munnaos-root`, `munnaos.home=LABEL=home`, `munnaos.resize=1`, `munnaos.provision=1`, `munnaos.recovery=1`.
- Produces: `/run/munnaos/boot.json` (partitions, sizes) and a recovery shell on failure.

- [ ] **Step 1: Write the failing boot test**

`scripts/test/ubuntu-boot.sh`: builds `work/out/munnaos.img` via `--create-ubuntu-disk`, boots under a 120 s timeout:

```sh
timeout 120 ./work/out/steamac-vm --kernel work/out/Image \
  --initrd work/out/munnaos-initramfs.cpio.gz --disk "$img" \
  --headless --log /tmp/munnaos-boot.log
```

then fails unless the log contains `Reached target` and a `munnaos login:` prompt (or `systemctl is-system-running` in a booted guest). On failure, print the last 40 console lines.

Run: `bash scripts/test/ubuntu-boot.sh` → FAIL (no initramfs yet / old logic).

- [ ] **Step 2: Replace `guest/initramfs/init`**

Boot sequence only:
1. mount `/proc`, `/sys`, `/dev`;
2. wait for `/dev/vda2` (home) and `/dev/vda1` (root), 10 s timeout;
3. if `munnaos.provision=1` (set by the host when it created the disk), `mke2fs -q -F -t ext4 -L home /dev/vda2`;
4. if `munnaos.resize=1` (default), `e2fsck -pf` then `resize2fs /dev/vda1` to the partition size;
5. mount root rw at `/newroot`, home at `/newroot/home`;
6. set hostname/timezone from cmdline if present;
7. `exec switch_root /newroot /sbin/init`;
8. any failure: start a shell on the console with `MunnaOS boot failed: <reason>`; never loop.

- [ ] **Step 3: Update the initramfs build step**

Keep static busybox, `mke2fs`, `e2fsck`, `resize2fs`; remove `mkfs.fat`, `fsck.fat`, `btrfstune`, and the SteamOS files. Size the initramfs in the build log.

- [ ] **Step 4: Run the boot test**

Run: `bash scripts/test/ubuntu-boot.sh`
Expected: PASS, console shows systemd and a `munnaos login:` prompt.

- [ ] **Step 5: Commit**

```bash
git add guest/initramfs/init scripts/steps/20-initramfs.sh scripts/test/ubuntu-boot.sh
git commit -m "feat: boot Ubuntu from the new initramfs"
```

---

### Task 5: Extend the kernel for Ubuntu and snap

**Files:**
- Create: `guest/kernel/config/30-ubuntu.config`
- Modify: `guest/kernel/build.sh` (include the fragment)
- Test: boot test (Task 4) plus `grep` of the built config.

**Interfaces:**
- Produces: `work/out/Image` and `work/out/kernel.config` containing `CONFIG_CGROUPS`, `CONFIG_USER_NS`, `CONFIG_SECCOMP`, `CONFIG_NF_TABLES`, `CONFIG_BLK_DEV_LOOP`, `CONFIG_SQUASHFS`, `CONFIG_SECURITY_APPARMOR`, `CONFIG_VIRTIO_FS`, `CONFIG_SND_VIRTIO`.

- [ ] **Step 1: Add a failing config assertion**

Create `scripts/test/kernel-config.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail
cfg=${1:-work/out/kernel.config}
for s in CONFIG_CGROUPS CONFIG_USER_NS CONFIG_SECCOMP CONFIG_NF_TABLES CONFIG_BLK_DEV_LOOP CONFIG_SQUASHFS CONFIG_SECURITY_APPARMOR CONFIG_VIRTIO_FS CONFIG_SND_VIRTIO; do
  grep -q "^$s=y" "$cfg" || { echo "missing $s"; exit 1; }
done
```

Run: `bash scripts/test/kernel-config.sh` → FAIL on the first missing symbol.

- [ ] **Step 2: Add `30-ubuntu.config`**

```config
CONFIG_CGROUPS=y
CONFIG_MEMCG=y
CONFIG_NAMESPACES=y
CONFIG_USER_NS=y
CONFIG_PID_NS=y
CONFIG_NET_NS=y
CONFIG_SECCOMP=y
CONFIG_SECCOMP_FILTER=y
CONFIG_NF_TABLES=y
CONFIG_NF_CONNTRACK=y
CONFIG_BLK_DEV_LOOP=y
CONFIG_SQUASHFS=y
CONFIG_SECURITY_APPARMOR=y
CONFIG_LSM="landlock,lockdown,yama,integrity,apparmor"
CONFIG_VIRTIO_FS=y
CONFIG_SND_VIRTIO=y
```

Merge it in `guest/kernel/build.sh` after `20-steamac.config` (same `olddefconfig` + `=m`→`=y` step).

- [ ] **Step 3: Rebuild and verify**

Run: `./guest/kernel/build.sh && bash scripts/test/kernel-config.sh`
Expected: PASS; boot test still passes.

- [ ] **Step 4: Commit**

```bash
git add guest/kernel/config/30-ubuntu.config guest/kernel/build.sh scripts/test/kernel-config.sh
git commit -m "feat: enable Ubuntu and snap requirements in the guest kernel"
```

---

### Task 6: Boot the dev desktop flavour to GDM

**Files:**
- Create: `scripts/steps/11-ubuntu-desktop.sh`
- Modify: `scripts/build-image.sh` (`desktop` step)
- Modify: `guest/integration/etc/gdm3/custom.conf` (AutomaticLogin for the dev image)
- Test: `scripts/test/ubuntu-gdm.sh`

**Interfaces:**
- Produces: `work/out/munnaos-desktop.img` (16 GiB ext4 with `ubuntu-desktop-minimal`), same boot path.

- [ ] **Step 1: Write the failing GDM test**

`scripts/test/ubuntu-gdm.sh` builds a disk from `munnaos-desktop.img`, boots windowed with `--display 1280x800 --frame-dump /tmp/gdm.png`, waits up to 180 s for `gnome-shell`/`gdm` in the console log, sends `SIGUSR1` for the frame dump, and fails if no shell process or no non-black screenshot appears.

- [ ] **Step 2: Build the desktop flavour in Docker**

`11-ubuntu-desktop.sh`: chroot into the staging tree, `apt-get -y --no-install-recommends install ubuntu-desktop-minimal`, clean apt lists, then `mke2fs -d` as in Task 1. Pin the same snapshot.

- [ ] **Step 3: Run and verify**

Run: `./scripts/build-image.sh desktop && bash scripts/test/ubuntu-gdm.sh`
Expected: PASS, GDM screen appears (llvmpipe, no Venus yet).

- [ ] **Step 4: Commit**

```bash
git add scripts/steps/11-ubuntu-desktop.sh scripts/build-image.sh guest/integration/etc/gdm3/custom.conf scripts/test/ubuntu-gdm.sh
git commit -m "feat: boot the Ubuntu desktop to GDM with software rendering"
```

---

### Task 7: Delete the SteamOS install path

**Files:**
- Delete: `host/launcher/Sources/steamac-vm/{RaucBundle,SteamOSLicense,SteamClientView,DiskCreator,DiskCreationFilesystem,CreateDiskCLI,CreateDiskWindow,Squashfs,Provision,ProvisionPayload}.swift`
- Delete: `scripts/keys/`, SteamOS steps `10-rootfs.sh`, `30-layer.sh`, `40-disk.sh`, `50-check.sh` (replace with Ubuntu equivalents), `scripts/test/provision-test-disk.sh`
- Modify: `host/launcher/Sources/steamac-vm/{Options,main,Settings,SettingsWindow,VM,AppBundle,DiskGrower,GPT,Ext4Probe}.swift`
- Modify: `scripts/config.env` (drop every `STEAMOS_*`/RAUC/desync pin)
- Modify: `build.sh`, `scripts/build-image.sh`
- Test: `tests/branding.sh` (extend) + build

**Interfaces:**
- Produces: no Valve image download, no RAUC/A-B/provision code; first run with no disk shows "Ubuntu installation arrives in M3"; `--create-ubuntu-disk` remains the dev path.

- [ ] **Step 1: Extend the failing gate**

In `tests/branding.sh`, add:

```bash
if grep -rInE 'RaucBundle|SteamOSLicense|steamdeck-images|store\.steampowered\.com/steamos' \
    --include='*.swift' --include='*.sh' --include='*.plist' host/launcher scripts; then
  say "SteamOS install path still present"
fi
```

Run: `bash tests/branding.sh` → FAIL.

- [ ] **Step 2: Delete and fix call sites**

Delete the files and directories above, then `swift build` and remove the remaining call sites. The first-run alert replaces the install window; `DiskGrower` now validates `root`/`home` names instead of SteamOS names. Remove the `dxmt` target from `build.sh` and every Valve pin from `config.env`.

- [ ] **Step 3: Build and gate**

Run: `cd host/launcher && ./build.sh` (with `DEVELOPER_DIR`), then `bash tests/branding.sh`
Expected: build complete; gate exit 0.

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "refactor: remove the SteamOS install path"
```

---

### Task 8: Dev run path and documentation

**Files:**
- Create: `scripts/run-ubuntu.sh`
- Modify: `run.sh` (keep upstream path; the new script is explicit)
- Modify: `README.md`, `manual/README.md`
- Test: run the script once.

**Interfaces:**
- `scripts/run-ubuntu.sh [--desktop] [--reset]` builds the image if missing, creates `work/out/munnaos.img` (or reuses it), and execs `munnaos-vm` with the Ubuntu kernel/initramfs/disk.

- [ ] **Step 1: Implement the script**

Flags: `--desktop` uses `munnaos-desktop.img`; `--reset` deletes and recreates the disk with confirmation. Default root 32 GiB, home 32 GiB.

- [ ] **Step 2: Verify**

Run: `bash scripts/run-ubuntu.sh --desktop` (manual window check), then quit and re-run to confirm the disk is reused.

- [ ] **Step 3: Document**

README: "M1 preview boots Ubuntu to a console/GDM via `scripts/run-ubuntu.sh`; the app installer arrives in M3." Manual: replace the SteamOS boot pages with the Ubuntu boot/disk pages.

- [ ] **Step 4: Commit**

```bash
git add scripts/run-ubuntu.sh README.md manual
git commit -m "docs: document the Ubuntu dev boot path"
```

---

### Task 9: CI base-image build

**Files:**
- Create: `.github/workflows/base-image.yml`
- Modify: `README.md` (artifact and release note)
- Test: workflow run on push.

**Interfaces:**
- Produces: a workflow on `ubuntu-24.04-arm` that runs `scripts/build-image.sh base`, zstd-compresses the image, writes `munnaos-base-<release>.img.zst` + `.sha256`, and uploads them as artifacts; on a tag, attaches them to the release.

- [ ] **Step 1: Write the workflow**

```yaml
name: base-image
on:
  push:
    paths: ["scripts/**", "guest/integration/**", ".github/workflows/base-image.yml"]
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-24.04-arm
    steps:
      - uses: actions/checkout@v4
      - run: ./scripts/build-image.sh builder base
      - run: zstd -19 -T0 -o munnaos-base.img.zst work/out/munnaos-base.img
      - uses: actions/upload-artifact@v4
        with: { name: munnaos-base, path: "munnaos-base.img*" }
```

- [ ] **Step 2: Trigger and verify**

Push the workflow; confirm the run uploads the artifact and the hash matches a local build.

- [ ] **Step 3: Commit**

```bash
git add .github/workflows/base-image.yml README.md
git commit -m "ci: build the Ubuntu base image on arm64 runners"
```

---

## Self-Review

- **Spec coverage:** base image (§8.1), disk layout (§8.2), boot (§8.3), kernel (§8.4), software-rendered desktop (§8.5) and SteamOS removal (§9) each map to a task. First-boot desktop install, reset, Venus and signing stay in M2–M4.
- **Step scan:** each task has a failing test first (image assertions, self-test, boot script, config grep, gate) and a runnable verification; deletion is compile-driven.
- **Type consistency:** `UbuntuDisk.create(path:baseImage:rootGiB:homeGiB:)` is defined once and consumed by Task 4's boot test and Task 8's script; labels `munnaos-root`/`home` are used consistently by fstab, initramfs and grower.
- **Review Focus:** blank home → Task 4 step 3; boot failure shell → Task 4 step 8; stale SteamOS → Task 7 gate; kernel gaps → Task 5; host write correctness → Task 3 self-test.
- **Proportion:** the plan carries paths, names, values and tests; implementation details stay with the builder.
