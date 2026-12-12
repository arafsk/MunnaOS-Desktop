#!/usr/bin/env bash
# Assert the built guest kernel has the Ubuntu/snap requirements.
set -euo pipefail
cfg=${1:-work/out/kernel.config}
[[ -f $cfg ]] || { echo "missing $cfg"; exit 1; }
for s in CONFIG_CGROUPS CONFIG_USER_NS CONFIG_SECCOMP CONFIG_NF_TABLES \
         CONFIG_BLK_DEV_LOOP CONFIG_SQUASHFS CONFIG_SECURITY_APPARMOR \
         CONFIG_VIRTIO_FS CONFIG_SND_VIRTIO; do
    grep -q "^$s=y" "$cfg" || { echo "missing $s"; exit 1; }
done
echo "kernel-config: ok"
