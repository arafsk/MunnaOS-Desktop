#!/bin/sh
# Install only the patched Venus Vulkan ICD into an Ubuntu staging root.
# Ubuntu's own Mesa/EGL/zink stay in place and drive GNOME; the ICD supplies the
# Venus protocol version the host virglrenderer was built against.
# Usage: install-ubuntu.sh STAGE_ROOT (MESA_TREE=/work/out/mesa-venus)
set -eu
ST=${1:?usage: install-ubuntu.sh STAGE_ROOT}
MESA=${MESA_TREE:-/work/out/mesa-venus}
LIB=$MESA/usr/lib/libvulkan_virtio.so
[ -f "$LIB" ] || { echo "missing $LIB (run guest/mesa/build.sh fetch aarch64)" >&2; exit 1; }

mkdir -p "$ST/opt/munnaos/mesa/lib" "$ST/usr/share/vulkan/icd.d" "$ST/etc/environment.d"
cp "$LIB" "$ST/opt/munnaos/mesa/lib/libvulkan_virtio.so"
# Ubuntu's stock virtio ICD speaks a different Venus protocol; ours wins.
rm -f "$ST/usr/share/vulkan/icd.d/virtio_icd.json" "$ST/usr/share/vulkan/icd.d/virtio_icd.aarch64.json"
cat > "$ST/usr/share/vulkan/icd.d/99_munnaos_venus.json" <<'JSON'
{"file_format_version":"1.0.1","ICD":{"api_version":"1.4.363","library_path":"/opt/munnaos/mesa/lib/libvulkan_virtio.so"}}
JSON
cat > "$ST/etc/environment.d/90-munnaos-gpu.conf" <<'ENV'
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/99_munnaos_venus.json
MESA_LOADER_DRIVER_OVERRIDE=zink
ENV
