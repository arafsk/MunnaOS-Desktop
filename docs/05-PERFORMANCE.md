# 05 — Performance and experience

## What the steamac project does (github.com/fxgl/steamac, from its README/wiki)
| Technique | Applies to us? |
|---|---|
| Lightweight VM engine (libkrun on Hypervisor.framework, no QEMU) | We use Apple's Virtualization.framework, which is also lightweight. Libkrun is a possible later experiment. |
| GPU path: guest Venus (Vulkan) -> virtio-gpu -> MoltenVK/KosmicKrisp -> Metal, with many patches | Big win for 3D, but needs custom host libraries. Virtualization.framework's Virtio GPU does not use Venus. Treat as a **Phase 6+ experiment**, not a requirement. |
| Report a realistic graphics-memory budget to the guest | Only relevant if the Venus path is adopted. |
| Apple hardware TSO for fast x86 translation (FEX) | Alternative for us: Rosetta for Linux via Virtualization.framework (optional). |
| Custom guest kernel, everything built in | Optional later; stock Ubuntu kernel first. |
| Thread priority (QoS) for VM threads | Try: run VM work on a high-QoS queue. |
| Background shader compilation on by default | Steam-specific; skip. |
| Trim unneeded services, short shutdown timeouts, no SSH server | Yes — apply to the base image. |
| Mac integration: audio, clipboard, live resize, shared folder, time zone sync | Yes — Phase 5. |
| Root filesystem never modified; overlays | Same idea as our design. |

## Defaults to try (measure each!)
- CPUs: half of the Mac's cores (min 2). RAM: 25–50% of Mac RAM (min 4 GB). Respect `VZVirtualMachineConfiguration` min/max limits.
- All devices VirtIO (disk, network, GPU, sound, entropy, balloon).
- Overlay disk: compare cache/sync modes of `VZDiskImageStorageDeviceAttachment` for speed vs. crash-safety.
- Guest: `zram` swap, `fstrim.timer`, disable unneeded services, fast boot target, `noatime` where safe.
- Display: Retina-aware scanout size; `automaticallyReconfiguresDisplay` (macOS 14+) and a guest agent for live resize.
- Rosetta for Linux (optional): lets ARM64 Linux run x86-64 programs.

## How to measure
Boot-to-desktop time, `fio` or `dd` disk tests inside the guest, UI smoothness (glmark2 or a browser benchmark), idle CPU on the Mac. Record numbers in DECISIONS.md.
