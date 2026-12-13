#!/bin/bash
# Step 10 (builder container): work/out/munnaos-base.img
#
# A minimal Ubuntu 26.04 LTS root filesystem on a 4 GiB ext4 image. The host
# copies it into the root partition of a GPT disk; the guest initramfs grows the
# filesystem to the partition and mounts home (formatted on first boot).
#
# No loop devices: mke2fs -d populates the filesystem directly from a staging
# tree. The chroot mounts /proc and binds /dev, so the builder runs privileged.
set -euo pipefail
. /src/scripts/config.env

OUT=${UBUNTU_IMAGE_OUT:-/work/out/munnaos-base.img}
GIB=${UBUNTU_IMAGE_GIB:-$BASE_IMAGE_GIB}
CACHE=/work/cache/ubuntu
TAR=$CACHE/ubuntu-base-$UBUNTU_RELEASE-base-arm64.tar.gz
mkdir -p "$CACHE" /work/out

log() { echo "[ubuntu-base] $*" >&2; }

if ! echo "$UBUNTU_BASE_SHA256  $TAR" | sha256sum -c - >/dev/null 2>&1; then
    log "downloading $UBUNTU_BASE_URL"
    curl -fL --retry 3 -o "$TAR.part" "$UBUNTU_BASE_URL"
    echo "$UBUNTU_BASE_SHA256  $TAR.part" | sha256sum -c -
    mv "$TAR.part" "$TAR"
fi

ST=$(mktemp -d)
tar -xpf "$TAR" -C "$ST"

# Device nodes belong to devtmpfs; mke2fs -d cannot create them.
rm -rf "$ST/dev"
mkdir -p "$ST/dev" "$ST/proc" "$ST/sys" "$ST/run" "$ST/tmp"
chmod 1777 "$ST/tmp"

SUITE=$(. "$ST/etc/os-release" && echo "$VERSION_CODENAME")
log "Ubuntu $UBUNTU_RELEASE ($SUITE), snapshot $UBUNTU_SNAPSHOT"

if [ -d /src/guest/integration ]; then
    cp -a /src/guest/integration/. "$ST/"
    log "copied guest integration"
fi

# Ubuntu Base is a container rootfs: it has no init. Install a minimal systemd
# userspace and the desktop's future prerequisites (no kernel package: the host
# provides the kernel).
cp /etc/resolv.conf "$ST/etc/resolv.conf"
mount -t proc proc "$ST/proc"
mount --bind /dev "$ST/dev"
trap 'umount "$ST/dev" 2>/dev/null || true; umount "$ST/proc" 2>/dev/null || true; rm -rf "$ST"' EXIT
# Phase 1: the base tarball's live sources, only to get a CA bundle, then pin
# apt to the Ubuntu snapshot for everything else (reproducible package set).
chroot "$ST" /usr/bin/env DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    apt-get update
chroot "$ST" /usr/bin/env DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    apt-get install -y --no-install-recommends ca-certificates
rm -f "$ST/etc/apt/sources.list.d/"* "$ST/etc/apt/sources.list"
cat > "$ST/etc/apt/sources.list" <<EOF
deb http://snapshot.ubuntu.com/ubuntu/$UBUNTU_SNAPSHOT $SUITE main restricted universe multiverse
deb http://snapshot.ubuntu.com/ubuntu/$UBUNTU_SNAPSHOT $SUITE-updates main restricted universe multiverse
deb http://snapshot.ubuntu.com/ubuntu/$UBUNTU_SNAPSHOT $SUITE-security main restricted universe multiverse
EOF
chroot "$ST" /usr/bin/env DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    apt-get update
chroot "$ST" /usr/bin/env DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold \
        systemd-sysv udev dbus netplan.io network-manager iproute2 iputils-ping \
        e2fsprogs ca-certificates tzdata locales console-setup keyboard-configuration passwd sudo \
        ${UBUNTU_PACKAGES:-}
chroot "$ST" /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get clean
rm -rf "$ST/var/lib/apt/lists"/*
# Desktop flavour: patched Venus/zink selected by our ICD/EGL files (M2).
if [ "${UBUNTU_ACCEL:-0}" = 1 ]; then
    [ -x /work/out/mesa-venus/usr/lib/libvulkan_virtio.so ] \
        || { echo "desktop image needs the patched Venus ICD: run guest/mesa/build.sh fetch aarch64" >&2; exit 1; }
    MESA_TREE=/work/out/mesa-venus sh /src/guest/mesa/install-ubuntu.sh "$ST"
    [ -f "$ST/usr/share/vulkan/icd.d/99_munnaos_venus.json" ] \
        || { echo "install-ubuntu.sh did not write the ICD" >&2; exit 1; }
    log "installed patched Venus ICD"
fi

# Every install must get its own machine-id; NetworkManager writes resolv.conf.
: > "$ST/etc/machine-id"
rm -f "$ST/etc/resolv.conf"
umount "$ST/dev"
umount "$ST/proc"
# mke2fs -d cannot create device nodes; devtmpfs supplies them at boot.
rm -rf "$ST/dev"
mkdir -p "$ST/dev"

rm -f "$OUT"
mke2fs -q -t ext4 -d "$ST" -L munnaos-root "$OUT" "${GIB}G"
sha256sum "$OUT" | sed "s|$OUT|$(basename "$OUT")|" > "$OUT.sha256"
log "built $OUT ($(du -h "$OUT" | cut -f1) allocated)"
