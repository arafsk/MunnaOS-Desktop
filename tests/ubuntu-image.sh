#!/usr/bin/env bash
# Assert the built Ubuntu base image is the pinned release and bootable.
set -euo pipefail
cd "$(dirname "$0")/.."

img=${BASE_IMG:-work/out/munnaos-base.img}
[[ -f $img ]] || { echo "missing $img"; exit 1; }

debugfs=${DEBUGFS:-}
if [[ -z $debugfs ]]; then
    for c in /opt/homebrew/opt/e2fsprogs/sbin/debugfs "$(command -v debugfs || true)"; do
        [[ -x $c ]] && debugfs=$c && break
    done
fi
[[ -n $debugfs ]] || { echo "debugfs not found (brew install e2fsprogs)"; exit 1; }

os_release=$("$debugfs" -R 'cat /usr/lib/os-release' "$img" 2>/dev/null)
grep -q '^VERSION_ID="26.04"' <<<"$os_release" || { echo "not Ubuntu 26.04"; exit 1; }
for p in /usr/lib/systemd/systemd /usr/bin/systemctl /usr/bin/apt-get \
         /etc/NetworkManager/conf.d/munnaos.conf /etc/gdm3/custom.conf \
         /usr/local/sbin/munnaos-firstboot /etc/netplan/50-munnaos.yaml \
         /etc/systemd/system/multi-user.target.wants/munnaos-firstboot.service \
         /etc/systemd/system/munnaos-network-check.service \
         /usr/local/sbin/munnaos-desktop-install /usr/bin/jq \
         /opt/munnaos/mesa/lib/libvulkan_virtio.so \
         /usr/share/vulkan/icd.d/99_munnaos_venus.json \
         /usr/lib/systemd/user-environment-generators/90-munnaos-gpu \
         /etc/systemd/system/multi-user.target.wants/munnaos-desktop-install.service; do
    "$debugfs" -R "stat $p" "$img" 2>/dev/null | grep -q 'Inode:' \
        || { echo "missing $p"; exit 1; }
done
installer=$("$debugfs" -R 'cat /usr/local/sbin/munnaos-desktop-install' "$img" 2>/dev/null)
grep -q 'sudo,adm' <<<"$installer" || { echo "installer does not add the user to sudo"; exit 1; }
grep -q 'Acquire::Retries=3' <<<"$installer" || { echo "installer apt has no retries"; exit 1; }
fstab=$("$debugfs" -R 'cat /etc/fstab' "$img" 2>/dev/null)
grep -q 'LABEL=home' <<<"$fstab" || { echo "fstab lacks home"; exit 1; }
grep -q 'LABEL=munnaos-root' <<<"$fstab" || { echo "fstab lacks root"; exit 1; }
echo "ubuntu-base: ok"
