#!/usr/bin/env bash
# Build everything MunnaOS needs, in dependency order. Each step is idempotent and can be
# re-run on its own (see manual/building.md). Needs: macOS 15+ on Apple silicon, Xcode, Homebrew,
# rustup, OrbStack (or another Docker with arm64 + privileged containers).
#
#   ./build.sh            host stack, guest kernel, Ubuntu base image, initramfs
#   ./build.sh host       only the macOS side (MoltenVK, KosmicKrisp on macOS 26+, libepoxy,
#                         virglrenderer, libkrun, launcher)
#   ./build.sh guest      only the guest side (kernel, Ubuntu base image, initramfs)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

host() {
    host/moltenvk/build.sh
    # KosmicKrisp needs Metal 4 (macOS 26+); without it the app offers MoltenVK only.
    if (($(sw_vers -productVersion | cut -d. -f1) >= 26)); then
        host/kosmickrisp/build.sh
    else
        echo "KosmicKrisp skipped: needs macOS 26 or newer" >&2
    fi
    host/libepoxy/build.sh
    host/virglrenderer/build.sh
    host/libkrun/build.sh
    host/launcher/build.sh
}

guest() {
    guest/kernel/build.sh
    guest/mesa/build.sh fetch aarch64
    scripts/build-image.sh builder base initramfs
}

case ${1:-all} in
    host) host ;;
    guest) guest ;;
    all) guest; host ;;  # Launcher packaging requires current guest artifacts.
    *) echo "usage: $0 [all|host|guest]" >&2; exit 64 ;;
esac
