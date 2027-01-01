#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 2：安装 Plasma Mobile 全家桶 + 高通手机栈
# 用法: sudo bash scripts/02-install-plasma.sh [rootfs目录] [内核deb] [固件deb]
set -euo pipefail
R="${1:-mobile-rootfs}"
KERNEL_DEB="${2:-/workspace/op6t-share/linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb}"
FIRMWARE_DEB="${3:-/workspace/op6t-share/firmware-oneplus-sdm845_20261230-4_all.deb}"
pr() { proot -0 -q qemu-aarch64-static -r "$R" "$@"; }

# 基础配置（首次进入前）
cat > "$R/etc/fstab" <<'EOF'
LABEL=userdata  /  ext4  defaults,noatime  0  1
EOF
printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost ip6-localhost ip6-loopback\n' > "$R/etc/hosts"
echo "op6t-mobile" > "$R/etc/hostname"
printf 'nameserver 223.5.5.5\nnameserver 119.29.29.29\nnameserver 114.114.114.114\nnameserver 8.8.8.8\n' > "$R/etc/resolv.conf"
cat > "$R/etc/apt/sources.list" <<'EOF'
deb [arch=arm64] https://mirrors.aliyun.com/debian trixie main contrib non-free non-free-firmware
deb [arch=arm64] https://mirrors.ustc.edu.cn/debian trixie main contrib non-free non-free-firmware
deb [arch=arm64] https://mirrors.tuna.tsinghua.edu.cn/debian trixie main contrib non-free non-free-firmware
deb [arch=arm64] https://deb.debian.org/debian trixie main contrib non-free non-free-firmware
EOF

echo "=== 内核与固件（deb 拷进 guest 再装，proot 内看不到宿主路径）==="
cp "$KERNEL_DEB" "$FIRMWARE_DEB" "$R/tmp/"
pr /usr/bin/dpkg -i "/tmp/$(basename "$KERNEL_DEB")" "/tmp/$(basename "$FIRMWARE_DEB")"
rm -f "$R/tmp/"*.deb

echo "=== apt update ==="
DEBIAN_FRONTEND=noninteractive pr /usr/bin/apt-get update

echo "=== Plasma Mobile 全家桶 ==="
PKGS="plasma-mobile plasma-mobile-tweaks plasma-nano plasma-settings maliit-keyboard
feedbackd hfd-service iio-sensor-proxy bluedevil modemmanager callaudiod
nftables apparmor
pipewire pipewire-pulse wireplumber powerdevil upower network-manager
synaptic flatpak bubblewrap libostree-1-1
sudo locales systemd-timesyncd file
mesa-vulkan-drivers libgl1-mesa-dri plasma-discover
rmtfs qrtr-tools hexagonrpcd tqftpserv
fonts-noto-cjk"
DEBIAN_FRONTEND=noninteractive pr /usr/bin/apt-get install -y --no-install-recommends $PKGS

echo "完成：$(grep -c 'install ok installed' "$R/var/lib/dpkg/status") 个包已安装"
