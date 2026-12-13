#!/bin/bash
# Step 11 (builder container): work/out/munnaos-desktop.img
# Development/testing flavour: the base image plus ubuntu-desktop-minimal, so
# M1 can verify GDM. The shipping first-boot install (M3) uses the minimal base.
set -euo pipefail
export UBUNTU_IMAGE_OUT=/work/out/munnaos-desktop.img
export UBUNTU_IMAGE_GIB=${UBUNTU_DESKTOP_GIB:-16}
export UBUNTU_ACCEL=1
export UBUNTU_PACKAGES="ubuntu-desktop-minimal mesa-vulkan-drivers vulkan-tools mesa-utils mesa-utils-extra"
exec /src/scripts/steps/10-ubuntu-base.sh
