# 01 — Architecture

## Components
| Part | What it does | Where |
|---|---|---|
| App (SwiftUI) | Window, buttons, progress screens | `Sources/MunnaOSDesktop` |
| Core library | Paths, manifest, downloads, checksums, disk files | `Sources/MunnaCore` |
| VM controller | Builds and runs the virtual machine with Apple's Virtualization.framework | `Sources/MunnaOSDesktop/VMController.swift` |
| Base image | Read-only Linux system image built by GitHub Actions | `base-image/` |
| Overlay disk | Per-user sparse disk that stores all changes | created on the Mac at first run |

## Data on the Mac
```
~/Library/Application Support/MunnaOS Desktop/
  images/<image-id>/base.img          read-only, downloaded + verified
  images/<image-id>/manifest.json
  users/<profile>/overlay.img         sparse, grows with use
  users/<profile>/efi-vars.fd         boot settings (UEFI variables)
  users/<profile>/machine-id.bin      VM machine identifier (required by Virtualization.framework)
  users/<profile>/profile.json        size limit, base image id, created/updated dates
```

## Boot flow
1. App starts the VM with two disks: `vda` = base image (attached READ-ONLY), `vdb` = overlay disk (read-write).
2. The Linux boot stage (initramfs) mounts the base as the lower layer and the overlay disk as the upper layer using **overlayfs**, then boots the combined result as `/`.
3. Everything the user writes lands in the upper layer, i.e. in `overlay.img` on the Mac.

## Option A (default): own Swift app on Virtualization.framework
- Pros: small, native, Apple-supported, fast on Apple Silicon, we control the first-run flow.
- Cons: no 3D acceleration via Venus (see docs/05), overlay must be done inside the guest (Ubuntu's `overlayroot` package does this; see docs/03).
- Reference: Apple's "Running GUI Linux in a virtual machine on a Mac" sample.

## Option B (fallback): wrap or fork UTM
- UTM (github.com/utmapp/UTM, Apache-2.0 with some LGPL/GPL parts) already runs Linux VMs, has snapshots and a scripting tool `utmctl`.
- Its QEMU backend can use qcow2 disks with a read-only backing file = the same idea as our overlay, with no guest changes.
- Cons: bigger codebase, QEMU build complexity, licence review needed for redistribution of a fork. A thin wrapper that requires users to install UTM is simpler but less "one app".
- Switch to Option B only if Option A fails the Phase 3 acceptance tests.

## Image delivery
GitHub Releases limits a single file to under 2 GB. The base image is therefore published as several `.part-aa`, `.part-ab`… files plus a `manifest.json` listing each part with its SHA-256. The app downloads the parts, verifies them, joins them and decompresses the result.

## CPU architecture
Apple Silicon runs ARM64 Linux at near-native speed. x86 Linux would need slow emulation and is out of scope. x86 *programs* inside ARM64 Linux can be run with Rosetta for Linux (Apple supports this in Virtualization.framework) — optional, Phase 6.
