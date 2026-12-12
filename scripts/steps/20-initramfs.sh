#!/bin/bash
# Step 20 (builder container): work/out/initramfs.cpio.gz
#   /init      = guest/initramfs/init
#   /bin/*     = static busybox (Debian busybox-static, pinned) + applet links
#   /bin/e2fsprogs/{mke2fs,e2fsck,resize2fs} = static e2fsprogs, built here
#                (first boot formats home; every boot grows root and home)
#   /etc/mke2fs.conf = the builder's, so guest ext4 features match the image
#   /dev/console, /dev/null nodes so PID 1 has a console before devtmpfs
# The kernel has every driver built in, so there are no modules.
# Reproducible: fixed mtimes, sorted entries, root ownership.
set -euo pipefail
. /src/scripts/config.env

OUT=/work/out/initramfs.cpio.gz
ST=$(mktemp -d)
trap 'rm -rf "$ST"' EXIT

fetch() { # fetch <url> <sha256> <file>
    if [[ ! -f $3 ]]; then
        curl -fL --retry 5 -o "$3.part" "$1"
        mv "$3.part" "$3"
    fi
    echo "$2  $3" | sha256sum -c - >/dev/null || { echo "sha256 mismatch: $3" >&2; exit 1; }
}
is_static() { file "$1" | grep -q 'statically linked' || { echo "$1 is not static" >&2; exit 1; }; }

# --- static mke2fs, e2fsck and resize2fs (cached per version)
E2FS=/work/cache/e2fsprogs/$E2FSPROGS_VERSION
if [[ ! -x $E2FS/mke2fs || ! -x $E2FS/e2fsck || ! -x $E2FS/resize2fs ]]; then
    mkdir -p "$E2FS"
    tarball=$E2FS/e2fsprogs-$E2FSPROGS_VERSION.tar.xz
    fetch "$E2FSPROGS_URL" "$E2FSPROGS_SHA256" "$tarball"
    B=$(mktemp -d)
    tar -xJf "$tarball" -C "$B"
    (cd "$B/e2fsprogs-$E2FSPROGS_VERSION" \
        && ./configure --disable-nls --disable-fuse2fs --disable-e2initrd-helper --disable-uuidd \
            --disable-debugfs --disable-imager --disable-defrag --disable-tdb \
            --enable-libuuid --enable-libblkid --without-libarchive LDFLAGS=-static >/dev/null \
        && make -j"$(nproc)" libs >/dev/null \
        && make -j"$(nproc)" -C misc mke2fs >/dev/null \
        && make -j"$(nproc)" -C e2fsck e2fsck >/dev/null \
        && make -j"$(nproc)" -C resize resize2fs >/dev/null)
    install -m 0755 "$B/e2fsprogs-$E2FSPROGS_VERSION/misc/mke2fs" "$E2FS/mke2fs"
    install -m 0755 "$B/e2fsprogs-$E2FSPROGS_VERSION/e2fsck/e2fsck" "$E2FS/e2fsck"
    install -m 0755 "$B/e2fsprogs-$E2FSPROGS_VERSION/resize/resize2fs" "$E2FS/resize2fs"
    rm -rf "$B"
fi
for t in "$E2FS/mke2fs" "$E2FS/e2fsck" "$E2FS/resize2fs"; do is_static "$t"; done

mkdir -p "$ST"/{bin,dev,etc,proc,sys,run,tmp,newroot}
install -m 0755 /bin/busybox "$ST/bin/busybox"
file "$ST/bin/busybox" | grep -q 'statically linked' || { echo "busybox is not static" >&2; exit 1; }
for a in $("$ST/bin/busybox" --list); do
    [[ $a == busybox ]] || ln -s busybox "$ST/bin/$a"
done
ln -s bin "$ST/sbin"
install -m 0755 /src/guest/initramfs/init "$ST/init"
mknod -m 0600 "$ST/dev/console" c 5 1
mknod -m 0666 "$ST/dev/null" c 1 3
# Private path: busybox ships an mke2fs applet that would shadow these names.
mkdir -p "$ST/bin/e2fsprogs"
for t in "$E2FS/mke2fs" "$E2FS/e2fsck" "$E2FS/resize2fs"; do
    install -m 0755 "$t" "$ST/bin/e2fsprogs/${t##*/}"
    strip "$ST/bin/e2fsprogs/${t##*/}"
done
install -m 0644 /etc/mke2fs.conf "$ST/etc/mke2fs.conf"

for a in sh mount umount switch_root sleep mkdir cat echo test true sync poweroff dd od tr; do
    [[ -e $ST/bin/$a ]] || { echo "busybox lacks applet $a" >&2; exit 1; }
done
for t in mke2fs e2fsck resize2fs; do
    [[ -x $ST/bin/e2fsprogs/$t ]] || { echo "missing e2fsprogs/$t" >&2; exit 1; }
done
"$ST/bin/sh" -n "$ST/init"

epoch=${SOURCE_DATE_EPOCH:-1767225600}   # 2026-01-01
find "$ST" -exec touch -h -d "@$epoch" {} +
(cd "$ST" && find . -mindepth 1 | LC_ALL=C sort | cpio --quiet -o -H newc -R 0:0 --reproducible) \
    | gzip -9 -n > "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
echo "[initramfs] $OUT: $(stat -c %s "$OUT") bytes, $("$ST/bin/busybox" | head -1)"
