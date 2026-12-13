#!/usr/bin/env bash
# Assert the desktop flavour ships Vulkan/GL tools, a virtio ICD and the GPU report.
set -euo pipefail
cd "$(dirname "$0")/.."
img=${BASE_IMG:-work/out/munnaos-desktop.img}
[[ -f $img ]] || { echo "missing $img"; exit 1; }
debugfs=${DEBUGFS:-}
if [[ -z $debugfs ]]; then
    for c in /opt/homebrew/opt/e2fsprogs/sbin/debugfs "$(command -v debugfs || true)"; do
        [[ -x $c ]] && debugfs=$c && break
    done
fi
[[ -n $debugfs ]] || { echo "debugfs not found"; exit 1; }
for p in /usr/bin/vulkaninfo /usr/bin/glxinfo /usr/bin/eglinfo \
         /usr/local/sbin/munnaos-gpu-report \
         /etc/systemd/system/graphical.target.wants/munnaos-gpu-report.service; do
    "$debugfs" -R "stat $p" "$img" 2>/dev/null | grep -q 'Inode:' || { echo "missing $p"; exit 1; }
done
"$debugfs" -R 'stat /usr/share/vulkan/icd.d/99_munnaos_venus.json' "$img" 2>/dev/null | grep -q 'Inode:' \
  || { echo "missing 99_munnaos_venus.json"; exit 1; }
json=$("$debugfs" -R 'cat /usr/share/vulkan/icd.d/99_munnaos_venus.json' "$img" 2>/dev/null)
grep -q '/opt/munnaos/mesa/lib/libvulkan_virtio.so' <<<"$json" || { echo "ICD points elsewhere"; exit 1; }
"$debugfs" -R 'stat /opt/munnaos/mesa/lib/libvulkan_virtio.so' "$img" 2>/dev/null | grep -q 'Inode:' \
  || { echo "missing patched libvulkan_virtio.so"; exit 1; }
icds=$("$debugfs" -R 'ls /usr/share/vulkan/icd.d' "$img" 2>/dev/null || true)
grep -q 'virtio_icd' <<<"$icds" && { echo "stock virtio ICD still present"; exit 1; }
echo "ubuntu-desktop-image: ok"
