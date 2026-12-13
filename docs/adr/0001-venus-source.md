# ADR 0001 — Venus source: stock Ubuntu Mesa or the patched steamac stack

**Date:** 2026-12-13
**Status:** accepted

## Context

M2 needs a Vulkan ICD in the Ubuntu 26.04 guest that can drive virglrenderer's
Venus over MoltenVK. Two candidates:

1. **Stock Ubuntu Mesa** (`mesa-vulkan-drivers` 26.0.8), whose `virtio_icd.json`
   is present after adding the package.
2. **steamac's patched Mesa 26.3.0-devel** (`guest/mesa`, commit 4cf09890) with
   venus-protocol 1.1.3, the pair the host virglrenderer was built against.

## Evidence

On the stock image (`munnaos-desktop.img`, Mesa 26.0.8), with `/dev/dri/card0`
and `renderD128` present and the virtio ICD installed:

- `vulkaninfo --summary` fails: `vkCreateInstance failed with ERROR_OUT_OF_HOST_MEMORY`.
- The guest kernel logs `response 0x1200 (command 0x200/0x201/0x202)`.
- The host worker logs `CtxCreate -> ErrRutabaga(ComponentError(22))` (EINVAL).
- Forcing `VK_DRIVER_FILES` to the virtio ICD alone does not change it.
- Adding `VIRGL_RENDERER_RENDER_SERVER` (`--gpu-flags 0x2c0`) does not change it;
  virglrenderer is already built with `ENABLE_SAME_PROCESS_RENDER_SERVER=1`.
- The host stack is pinned to venus-protocol 1.1.3 (virglrenderer build log).

The host accepts no stock-Mesa Venus context; the likely cause is a protocol/UAPI
mismatch between Mesa 26.0.8's Venus and the host's venus-protocol 1.1.3, not a
missing GPU device.

## Decision

Use **steamac's patched Mesa** from `guest/mesa` (aarch64 only) in a private
prefix (`/opt/munnaos/mesa`), selected with a Vulkan ICD JSON and an EGL vendor
JSON, leaving Ubuntu's own Mesa installed as the software fallback.

## Consequences

- The patched tree must be rebuilt for each app/guest update; it is not an apt
  package.
- The host and guest Venus versions stay paired; upgrading one requires the other.
- If a future Ubuntu Mesa matches the host protocol, the private stack can be
  dropped; re-run `scripts/test/ubuntu-venus.sh` to check.

## Fallback

If no Venus device is available, GNOME stays on llvmpipe (M1 behaviour); GDM and
console boot must still pass.

## Selection at runtime

A systemd user-environment generator (`90-munnaos-gpu`) exports
`VK_ICD_FILENAMES` and `MESA_LOADER_DRIVER_OVERRIDE=zink` only when the patched
ICD and `/dev/dri/renderD128` exist. Without them, GNOME keeps Mesa's default
(llvmpipe), so a missing Venus device degrades instead of breaking the session.
