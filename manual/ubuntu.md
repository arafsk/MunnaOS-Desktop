# Ubuntu guest (M1)

MunnaOS Desktop boots a locally built Ubuntu 26.04 LTS arm64 root filesystem.

## Build

```sh
./build.sh                      # host stack, guest kernel, Ubuntu base, initramfs
./scripts/build-image.sh desktop  # optional GDM flavour (ubuntu-desktop-minimal)
```

## Disk layout

A MunnaOS disk is one GPT with two ext4 partitions:

| Partition | Size | Purpose |
|---|---|---|
| `root` (vda1) | 32 GiB | Ubuntu base image, grown to the partition on boot |
| `home` (vda2) | rest | user data; formatted on first boot, grown by the initramfs |

The host never formats ext4. `scripts/run-ubuntu.sh` creates the sparse disk and
copies the base image into `root`; the guest initramfs formats a blank `home`,
runs `e2fsck` + `resize2fs` on both partitions, and `switch_root`s to systemd.

## Use it today

```sh
./scripts/use-today.sh
```

Creates the disk in Application Support (where the app looks) and opens the app;
log in as `munnaos` / `munnaos`.

## Run

```sh
./scripts/run-ubuntu.sh            # console
./scripts/run-ubuntu.sh --desktop  # GDM (software rendering)
./scripts/run-ubuntu.sh --reset    # recreate the disk (asks first)
```

The dev user is `munnaos` / `munnaos` (created by `munnaos-firstboot`).

## Grow

`Settings → Advanced → Grow Disk…` (or `--grow-disk PATH --home-gib N`) extends
the image and the `home` partition; the next boot grows ext4.

## Acceleration (M2)

The desktop image ships the patched Venus ICD from `guest/mesa`:

```sh
./guest/mesa/build.sh fetch aarch64
./scripts/build-image.sh desktop
```

The ICD lives at `/opt/munnaos/mesa/lib/libvulkan_virtio.so`; Ubuntu's Mesa,
EGL and zink remain in place. `VK_ICD_FILENAMES` selects it and
`MESA_LOADER_DRIVER_OVERRIDE=zink` puts GNOME on Venus. `scripts/test/ubuntu-venus.sh`
requires a `Virtio-GPU Venus` device and zink in the greeter.

A disk created before M2 keeps its old image; recreate it (`./scripts/run-ubuntu.sh --reset`)
after rebuilding the desktop image.

Fallback: remove or rename `/usr/share/vulkan/icd.d/99_munnaos_venus.json`.
The user-environment generator probes for a Venus device and then exports nothing,
so GNOME returns to llvmpipe and still boots.

## In-app installer

Arrives in M3. In M1, first launch without a disk shows a placeholder; create a
disk with `scripts/run-ubuntu.sh --create-only` and select it in Settings.

## Tests

```sh
bash scripts/test/ubuntu-boot.sh
bash scripts/test/ubuntu-gdm.sh
bash scripts/test/ubuntu-boot-negative.sh
```
