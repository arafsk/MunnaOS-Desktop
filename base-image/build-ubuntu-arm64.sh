#!/usr/bin/env bash
# Builds the Ubuntu 24.04 ARM64 base disk image.
# Run as root on Linux ARM64 (e.g. GitHub-hosted ubuntu-24.04-arm runner).
# Output: raw GPT disk image with a 512 MiB EFI System Partition and an ext4 root.
# At runtime the base image is attached read-only; all user changes go to the
# second disk (/dev/vdb) through Ubuntu's overlayroot package.
set -euo pipefail

IMG="${IMG:-out/ubuntu-24.04-arm64-desktop.img}"
SIZE="${SIZE:-12G}"
SUITE="${SUITE:-noble}"
MIRROR="${MIRROR:-http://ports.ubuntu.com/ubuntu-ports}"
DESKTOP_PKG="${DESKTOP_PKG:-ubuntu-desktop-minimal}"
OVERLAY_DEV="${OVERLAY_DEV:-/dev/vdb}"
GUEST_HOSTNAME="${GUEST_HOSTNAME:-munnaos}"
GUEST_USER="${GUEST_USER:-munna}"
GUEST_PASSWORD="${GUEST_PASSWORD:-munna}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
ROOT="$WORK/root"
LOOP=""

log() { printf '==> %s\n' "$*"; }

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ "$(uname -m)" = "aarch64" ] || { echo "needs an ARM64 Linux host" >&2; exit 1; }
for tool in debootstrap parted mkfs.vfat mkfs.ext4 losetup chroot; do
  command -v "$tool" >/dev/null 2>&1 || { echo "missing tool: $tool" >&2; exit 1; }
done

cleanup() {
  set +e
  if [ -n "${ROOT:-}" ]; then
    # Unmount deepest mounts first; /sys is a recursive bind mount.
    for d in sys dev/pts dev proc boot/efi; do
      if mountpoint -q "$ROOT/$d" 2>/dev/null; then
        umount -R "$ROOT/$d" 2>/dev/null || umount -l -R "$ROOT/$d" 2>/dev/null
      fi
    done
    umount "$ROOT" 2>/dev/null || umount -l "$ROOT" 2>/dev/null
  fi
  if [ -n "$LOOP" ]; then losetup -d "$LOOP" 2>/dev/null; fi
  rm -rf "$WORK" 2>/dev/null
}
trap cleanup EXIT

mkdir -p "$(dirname "$IMG")" "$ROOT"
rm -f "$IMG"
truncate -s "$SIZE" "$IMG"
LOOP="$(losetup --find --show --partscan "$IMG")"
log "Using loop device $LOOP for $IMG"

parted -s "$LOOP" mklabel gpt \
  mkpart ESP fat32 1MiB 513MiB set 1 esp on \
  mkpart root ext4 513MiB 100%
partprobe "$LOOP" 2>/dev/null || true
for _ in $(seq 1 20); do
  [ -b "${LOOP}p1" ] && [ -b "${LOOP}p2" ] && break
  sleep 0.5
done
[ -b "${LOOP}p1" ] && [ -b "${LOOP}p2" ] || { echo "partitions did not appear" >&2; exit 1; }

mkfs.vfat -F32 -n EFI "${LOOP}p1" >/dev/null
mkfs.ext4 -F -L munna-root -m 1 "${LOOP}p2" >/dev/null

mount "${LOOP}p2" "$ROOT"
mkdir -p "$ROOT/boot/efi"
mount "${LOOP}p1" "$ROOT/boot/efi"

log "Running debootstrap ($SUITE)..."
KEYRING=/usr/share/keyrings/ubuntu-archive-keyring.gpg
DBOOT=(debootstrap --arch=arm64 --components=main,universe
  --include=systemd-sysv,locales,ca-certificates)
if [ -f "$KEYRING" ]; then DBOOT+=(--keyring="$KEYRING"); fi
"${DBOOT[@]}" "$SUITE" "$ROOT" "$MIRROR"

# Files that ship inside the image (systemd units etc.)
cp -a "$HERE/rootfs-overlay/." "$ROOT/"
# The mount unit needs the mount point to exist (git does not keep empty folders).
mkdir -p "$ROOT/mnt/macshare"
# The unit file name must match its mount point: /mnt/macshare -> mnt-macshare.mount.
sed -i "s|/dev/vdb|$OVERLAY_DEV|g" "$ROOT/etc/systemd/system/munna-resize-overlay.service"

# DNS inside the chroot for apt.
rm -f "$ROOT/etc/resolv.conf"
cp -L /etc/resolv.conf "$ROOT/etc/resolv.conf" || true

cat > "$ROOT/etc/hostname" <<EOF
$GUEST_HOSTNAME
EOF
cat > "$ROOT/etc/hosts" <<EOF
127.0.0.1 localhost
127.0.1.1 $GUEST_HOSTNAME
::1 localhost ip6-localhost ip6-loopback
EOF

cat > "$ROOT/etc/fstab" <<FSTAB
LABEL=munna-root  /          ext4  defaults,noatime  0 1
LABEL=EFI         /boot/efi  vfat  ro,umask=0077     0 1
FSTAB

rm -f "$ROOT/etc/apt/sources.list"
mkdir -p "$ROOT/etc/apt/sources.list.d"
cat > "$ROOT/etc/apt/sources.list.d/ubuntu.sources" <<SRC
Types: deb
URIs: $MIRROR
Suites: $SUITE $SUITE-updates $SUITE-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
SRC

# Overlay: root is read-only, all writes land on the second disk.
# /etc/overlayroot.local.conf is the package-recommended place for local settings
# (verified against the overlayroot package docs: man overlayroot.conf).
printf 'overlayroot="device:dev=%s,timeout=30,recurse=0"\n' "$OVERLAY_DEV" > "$ROOT/etc/overlayroot.local.conf"

# Do not start services while installing packages inside the chroot.
cat > "$ROOT/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod +x "$ROOT/usr/sbin/policy-rc.d"

mkdir -p "$ROOT/dev" "$ROOT/dev/pts" "$ROOT/proc" "$ROOT/sys"
mount --bind /dev "$ROOT/dev"
mount --bind /dev/pts "$ROOT/dev/pts"
mount -t proc proc "$ROOT/proc"
mount --rbind /sys "$ROOT/sys"

log "Installing packages in chroot (this takes a while)..."
chroot "$ROOT" /usr/bin/env DEBIAN_FRONTEND=noninteractive \
  DESKTOP_PKG="$DESKTOP_PKG" GUEST_USER="$GUEST_USER" GUEST_PASSWORD="$GUEST_PASSWORD" \
  /bin/bash -euxo pipefail <<'CHROOT'
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
apt-get update
apt-get install -y \
    linux-image-generic grub-efi-arm64 initramfs-tools \
    "$DESKTOP_PKG" xserver-xorg overlayroot spice-vdagent network-manager \
    openssh-client zram-tools sudo e2fsprogs

# Default desktop user, auto-login (personal VM).
if ! id -u "$GUEST_USER" >/dev/null 2>&1; then
  useradd -m -s /bin/bash -G sudo "$GUEST_USER"
fi
for g in audio video plugdev netdev input; do
  if getent group "$g" >/dev/null 2>&1; then usermod -aG "$g" "$GUEST_USER"; fi
done
echo "$GUEST_USER:$GUEST_PASSWORD" | chpasswd
echo "$GUEST_USER ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/90-$GUEST_USER"
chmod 0440 "/etc/sudoers.d/90-$GUEST_USER"
mkdir -p /etc/gdm3
# Use the X11 session: spice-vdagent clipboard + automatic display resize are
# reliable there, while Wayland needs 3D acceleration Virtualization.framework
# does not provide. xserver-xorg is installed above for this.
cat > /etc/gdm3/custom.conf <<GDM
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=$GUEST_USER
WaylandEnable=false
GDM

# Locale and timezone.
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8
ln -sf /usr/share/zoneinfo/UTC /etc/localtime

# Bootloader + initramfs (overlayroot hook is added by update-initramfs).
update-grub
grub-install --target=arm64-efi --efi-directory=/boot/efi --removable --no-nvram --bootloader-id=ubuntu
update-initramfs -u -k all

# Services.
systemctl set-default graphical.target
for unit in NetworkManager gdm3 spice-vdagentd munna-resize-overlay.service mnt-macshare.mount; do
  systemctl enable "$unit"
done
systemctl disable --now apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true

# Fresh machine id per overlay; trim apt caches.
truncate -s 0 /etc/machine-id
apt-get clean
rm -rf /var/lib/apt/lists/*
CHROOT

rm -f "$ROOT/usr/sbin/policy-rc.d"
sync
log "Base image ready: $IMG ($(du -h "$IMG" | cut -f1) on disk, $SIZE logical)"
