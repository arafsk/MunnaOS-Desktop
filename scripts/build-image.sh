#!/bin/bash
# Build the Ubuntu guest artifacts (run on the macOS host).
#
#   work/out/initramfs.cpio.gz    boot stage (busybox + guest/initramfs/init)
#
# The image steps run in a privileged linux/arm64 OrbStack container built from
# docker/steamac.disk-builder.Dockerfile (pinned). Cached downloads live in work/cache/.
#
# Usage: scripts/build-image.sh [step...]
#   steps: builder base desktop initramfs   (default: base, in order)
# Env:   UBUNTU_DESKTOP_GIB (default 16) for the desktop flavour,
#        SOURCE_DATE_EPOCH for reproducible initramfs timestamps.
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=$REPO/work
. "$REPO/scripts/config.env"

# Receipts are taken on the host: containers do not need Git/Python installed.
artifacts() { python3 "$REPO/scripts/guest-artifacts.py" "$@"; }

steps=("$@")
[[ ${#steps[@]} -gt 0 ]] || steps=(base)

mkdir -p "$WORK/out" "$WORK/cache"

run_in_builder() {
    # /src: repo (read-only), /work: work dir. --privileged for loop devices.
    docker run --rm --privileged --platform linux/arm64 \
        -e UBUNTU_DESKTOP_GIB -e SOURCE_DATE_EPOCH \
        -v "$REPO:/src:ro" -v "$WORK:/work" \
        "$BUILDER_IMAGE" "$@"
}

for step in "${steps[@]}"; do
    echo "=== step: $step"
    case $step in
        builder)
            docker build --platform linux/arm64 -t "$BUILDER_IMAGE" \
                --build-arg BUILDER_BASE="$BUILDER_BASE" \
                --build-arg DEBIAN_SNAPSHOT="$DEBIAN_SNAPSHOT" \
                -f "$REPO/docker/steamac.disk-builder.Dockerfile" "$REPO/docker"
            ;;
        base)      run_in_builder /src/scripts/steps/10-ubuntu-base.sh ;;
        desktop)   run_in_builder /src/scripts/steps/11-ubuntu-desktop.sh ;;
        initramfs)
            inputs=$(artifacts begin initramfs)
            run_in_builder /src/scripts/steps/20-initramfs.sh
            artifacts finish initramfs "$inputs"
            ;;
        *) echo "unknown step $step" >&2; exit 2 ;;
    esac
done
