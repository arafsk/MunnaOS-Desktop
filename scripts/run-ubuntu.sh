#!/usr/bin/env bash
# Boot the Ubuntu guest built by scripts/build-image.sh.
#   scripts/run-ubuntu.sh            console flavour (munnaos-base.img)
#   scripts/run-ubuntu.sh --desktop  GDM flavour (munnaos-desktop.img)
#   scripts/run-ubuntu.sh --reset    recreate the disk (asks first)
#   scripts/run-ubuntu.sh --create-only  create the disk, do not boot
set -euo pipefail
cd "$(dirname "$0")/.."

VM=work/out/steamac-vm
IMG=work/out/munnaos.img
BASE=work/out/munnaos-base.img
KERNEL=work/out/Image
INITRD=work/out/initramfs.cpio.gz
DESKTOP=0
RESET=0
CREATE_ONLY=0

for arg in "$@"; do
    case $arg in
        --desktop) DESKTOP=1 ;;
        --reset) RESET=1 ;;
        --create-only) CREATE_ONLY=1 ;;
        -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
        *) echo "unknown argument: $arg" >&2; exit 64 ;;
    esac
done

if [[ $DESKTOP == 1 ]]; then
    BASE=work/out/munnaos-desktop.img
    IMG=work/out/munnaos-desktop-disk.img
fi

for f in "$VM" "$KERNEL" "$INITRD"; do
    [[ -e $f ]] || { echo "missing $f: run ./build.sh first" >&2; exit 1; }
done
[[ -f $BASE ]] || { echo "missing $BASE: run ./scripts/build-image.sh base" >&2; exit 1; }

provision=""
if [[ $RESET == 1 && -f $IMG ]]; then
    read -r -p "Delete $IMG and its home data? [y/N] " answer
    [[ $answer == y || $answer == Y ]] || exit 1
    rm -f "$IMG" "$IMG.provisioned"
fi

if [[ ! -f $IMG ]]; then
    "$VM" --create-ubuntu-disk "$IMG" --base-image "$BASE" \
        --ubuntu-root-gib 32 --ubuntu-home-gib 32
    provision=" munnaos.provision=1"
fi

[[ $CREATE_ONLY == 1 ]] && { echo "created $IMG"; exit 0; }

"$VM" --kernel "$KERNEL" --initrd "$INITRD" --disk "$IMG" \
    --cmdline "console=hvc0 loglevel=4 rootwait root=/dev/vda1 rw${provision}"
touch "$IMG.provisioned"
