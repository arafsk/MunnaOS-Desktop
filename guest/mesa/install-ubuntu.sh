#!/bin/sh
# Install the patched aarch64 Venus/zink stack into an Ubuntu staging root.
# Usage: install-ubuntu.sh STAGE_ROOT (MESA_TREE=/work/out/mesa-venus)
set -eu
ST=${1:?usage: install-ubuntu.sh STAGE_ROOT}
MESA=${MESA_TREE:-/work/out/mesa-venus}
[ -d "$MESA/usr" ] || { echo "missing $MESA/usr (run guest/mesa/build.sh fetch aarch64)" >&2; exit 1; }

mkdir -p "$ST/opt/munnaos/mesa/usr"
cp -a "$MESA/usr/." "$ST/opt/munnaos/mesa/usr/"

mkdir -p "$ST/usr/share/vulkan/icd.d" "$ST/usr/share/glvnd/egl_vendor.d" "$ST/etc/environment.d"
# Ubuntu's stock virtio ICD is incompatible with the host's venus-protocol; ours wins.
rm -f "$ST/usr/share/vulkan/icd.d/virtio_icd.json" "$ST/usr/share/vulkan/icd.d/virtio_icd.aarch64.json"
cat > "$ST/usr/share/vulkan/icd.d/99_munnaos_venus.json" <<'JSON'
{"file_format_version":"1.0.1","ICD":{"api_version":"1.4.363","library_path":"/opt/munnaos/mesa/usr/lib/libvulkan_virtio.so"}}
JSON
cat > "$ST/usr/share/glvnd/egl_vendor.d/99_munnaos.json" <<'JSON'
{"file_format_version":"1.0.0","ICD":{"library_path":"/opt/munnaos/mesa/usr/lib/libEGL_mesa.so.0"}}
JSON
cat > "$ST/etc/environment.d/90-munnaos-gpu.conf" <<'ENV'
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/99_munnaos_venus.json
MESA_LOADER_DRIVER_OVERRIDE=zink
LD_LIBRARY_PATH=/opt/munnaos/mesa/usr/lib
ENV
