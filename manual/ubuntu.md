# Ubuntu guest: install, first boot and reset (M3)

MunnaOS Desktop runs Ubuntu 26.04 LTS arm64 in a lightweight VM. The app
downloads a small base image, writes a sparse disk, and lets the guest install
its desktop on first boot. This manual covers that flow; building the images is
in [building.md](building.md) and the design is in
`docs/superpowers/specs/2026-12-12-munnaos-desktop-design.md`.

## Install (first launch)

Launch **MunnaOS Desktop** without a disk. The installer asks for:

- where to keep the disk (default
  `~/Library/Application Support/com.arafsk.munnaos/munnaos.img`),
- home storage (8–4096 GiB; the system partition is a fixed 32 GiB),
- user name, password, computer name, time zone, keyboard and locale
  (defaults come from the Mac).

It then downloads the pinned base image from the project's GitHub release
(about 150 MB, resumable), verifies its SHA256 **before any disk write**, and
writes the root partition. A poisoned or truncated download fails the hash check
and leaves no disk behind; **Try Again** restarts from the same partial file.
The transient config disk (`munnaos.img.config`) is the only place the password
is stored, and it is deleted when the first boot finishes.

## First boot

The VM boots the base image with the config disk attached as `/dev/vdb`. The
guest rewrites apt to the live Ubuntu archive, installs
`ubuntu-desktop-minimal` plus Mesa/Vulkan, creates the user over `/home` (or
reuses it after a reset), sets hostname/time zone/keyboard/locale, enables GDM
and reboots into the desktop. Expect **15–25 minutes on a good connection**;
progress appears in the installer window and in the boot overlay/pill
(`munnaos-install: <pct> <text>`). An apt or mirror failure is shown and the
installer can be retried; quitting leaves the disk so the next start continues.

## What lives where

| Path | Purpose |
|---|---|
| `…/com.arafsk.munnaos/munnaos.img` | the sparse GPT disk (root + home) |
| `munnaos.img.zst` | the verified compressed base image (reused by reset) |
| `munnaos.img.config` | transient first-boot config disk, deleted after install |

`root` is a fixed 32 GiB ext4 partition rebuilt on reset; `home` is the last
partition, formatted by the guest on first boot and grown on the next boot after
**Settings → Advanced → Grow Disk…**.

## Reset (keep files)

**Settings → Advanced → Reset System (keep files)…** asks for the user name and
password to recreate and a typed `RESET` confirmation. The app stops Ubuntu,
rewrites only the `root` partition from the cached (hash-verified) base image
while the GPT and `home` stay byte-for-byte untouched, writes a fresh config
disk and starts again. The guest then reinstalls the desktop; files and settings
in `/home` survive, applications and system changes do not. Without a running
VM the same rewrite is:

```sh
./work/out/steamac-vm --reset-ubuntu PATH --image-manifest UbuntuImage.json \
    --config '{"user":"munnaos","password":"…","timezone":"UTC","keymap":"us","locale":"en_US.UTF-8"}'
```

The reset refuses while the disk is held by another VM (flock).

## Base image and the pinned manifest

`scripts/release-image.sh` compresses `work/out/munnaos-base.img` with zstd -19,
writes `munnaos-base-26.04.img.zst`, its `.sha256`, and
`work/out/UbuntuImage.json`:

```json
{"release":"26.04.1","url":"https://github.com/…/releases/download/m3/munnaos-base-26.04.img.zst","sha256":"…","bytes":4294967296}
```

`MUNNAOS_PIN=1 ./scripts/release-image.sh` also copies it to
`host/launcher/Resources/UbuntuImage.json`; `bundle.sh` ships that file inside
the app, and `dist.sh` refuses a missing, malformed or stale copy.

The manifest hashes the compressed release asset, so it belongs to the build
that published it. When CI builds a tag, adopt the `UbuntuImage.json` it uploads
(do not re-pin from a local rebuild: the base image is not byte-reproducible).
`bash scripts/test/ubuntu-manifest.sh --release` downloads the published asset
and checks the pinned SHA; without `--release` the test checks a fresh local
`release-image.sh` run. The `m3` tag's source tree predates the uploaded pin;
`main` after the tag carries the matching manifest. The CI
workflow `.github/workflows/base-image.yml` fetches the patched Mesa tree, builds
the base image, pins the manifest, checks it, keeps the artifact for branch
builds and attaches the image, its `.sha256` and the manifest to every `m*` tag's
release. After rebuilding the base image locally, regenerate the pin (the
manifest test fails until you do).

## CLI

```sh
# prepare a disk + config disk (no VM), printing install: <pct>
--install-ubuntu PATH --image-manifest FILE --config JSON [--ubuntu-root-gib N] [--ubuntu-home-gib N] [--force]
# rebuild root and write a fresh config disk (no VM), printing reset: <pct>
--reset-ubuntu PATH --image-manifest FILE --config JSON
```

## Tests

```sh
./work/out/steamac-vm --selftest-ubuntu-image   # download/verify/sparse-write, quick
bash scripts/test/ubuntu-install-cli.sh    # CLI install; SLOW=1 boots to GDM
bash scripts/test/ubuntu-installer-ui.sh   # installer screens, no Steam words
bash scripts/test/ubuntu-reset.sh          # reset keeps home; SLOW=1 boots
bash scripts/test/ubuntu-manifest.sh       # pinned manifest matches the image
./work/out/steamac-vm --selftest-ubuntu-image
./work/out/steamac-vm --selftest-ubuntu-config
./work/out/steamac-vm --selftest-settings  # Settings + installer screenshots
```

The slow gates (`ubuntu-install.sh`, `SLOW=1` on the CLI and reset scripts) need
network and 15–25 minutes per first boot.
