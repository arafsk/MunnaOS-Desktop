# 03 — Overlay design (read before Phase 3)

## Goal
Base system = read-only, shared, never changed. User changes = separate sparse file on the Mac that grows.

## Approach for Ubuntu (Option A)
Ubuntu has a package called **overlayroot**. It makes the root filesystem read-only and puts a writable overlay on top, optionally on a separate disk.
- Install `overlayroot` in the base image.
- Configure it to use the second virtual disk. Verified against the `overlayroot` package config docs and initramfs script (`overlayroot` 0.18, Debian/Ubuntu):
  `overlayroot="device:dev=/dev/vdb,timeout=30,recurse=0"`
  The local setting is written to `/etc/overlayroot.local.conf` (the package-recommended file for local overrides; `/etc/overlayroot.conf` is the package default and may be replaced on upgrades).
- The overlay disk must already contain a filesystem when the guest boots. macOS cannot create ext4, so we ship `overlay-template.img` (a tiny, pre-made ext4 file) in the Release. The app copies it (APFS copy-on-write clone, instant), then extends the file to the size limit (sparse, costs no space).
- A small systemd unit in the base image runs `resize2fs` on the overlay device at boot so the filesystem fills the extended file (ext4 supports online growing while mounted; still needs a real-VM test in Phase 3).

## Why the file "grows over time"
A sparse file reports a big logical size but uses disk space only for blocks that were actually written. APFS supports this. Check with `ls -ls` (allocated blocks) vs `ls -l` (logical size) or `du -h`.

## Guest desktop details
- The guest desktop uses the **X11** session (`WaylandEnable=false` in `/etc/gdm3/custom.conf`, with `xserver-xorg` installed) because `spice-vdagent` clipboard sharing and automatic display resizing are reliable there; Wayland would need 3D acceleration Virtualization.framework does not provide.
- The shared folder mount unit must be named `mnt-macshare.mount` (systemd derives the unit name from the mount point `/mnt/macshare`; `munna-macshare.mount` would be ignored). The build script also creates `/mnt/macshare` because git does not keep empty folders. `scripts/verify.sh` checks the name matches `Where=`.

## Things the agent must handle
- **Does not shrink.** Deleting files in Linux does not shrink the file on the Mac by itself. Phase 6: enable discard/TRIM if Virtualization.framework passes it through (test); otherwise offer "Reset system" and an optional "export my home folder, reset, re-import".
- **Base updates.** An overlay only matches the base it was made with. Store the base image id in `profile.json`. When a newer base exists: pin by default; offer "Upgrade (keeps your home folder only)" which creates a fresh overlay and copies `/home` over via the shared folder.
- **Safety.** Never attach the base image read-write. Verify its checksum after unpack and refuse to start if it differs.
- **Crash safety.** Ask the owner nothing; choose the safer disk sync mode for the overlay when testing performance (see docs/05).
- **Other distros** (Phase 7): Fedora uses dracut (look for an overlay/`rd.overlay` style option); Arch uses mkinitcpio (custom hook or the `overlayfs` hook if available). Verify with upstream docs.

## Option B reminder
If this fails, QEMU's qcow2 backing-file feature gives the same behaviour on the host side: base image = read-only backing file, per-user qcow2 file stores changes and grows.
