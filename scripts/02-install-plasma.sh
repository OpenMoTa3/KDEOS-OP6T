#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 2：安装 Plasma Mobile 全家桶 + 高通手机栈
# 用法: sudo bash scripts/02-install-plasma.sh [rootfs目录] [内核deb] [固件deb]
set -euo pipefail
R="${1:-mobile-rootfs}"
KERNEL_DEB="${2:-/workspace/op6t-share/linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb}"
FIRMWARE_DEB="${3:-/workspace/op6t-share/firmware-oneplus-sdm845_20261230-4_all.deb}"
pr() {
  if [ "$(uname -m)" != "aarch64" ]; then
    proot -0 -q qemu-aarch64-static -r "$R" "$@"
  else
    proot -0 -r "$R" "$@"   # ARM 原生（GitHub ubuntu-24.04-arm），无需 qemu
  fi
}

# 预置 apt deb 缓存（CI 缓存加速：CACHE_DIR 指向宿主缓存目录）
if [ -n "${CACHE_DIR:-}" ] && [ -d "$CACHE_DIR/debs" ]; then
  mkdir -p "$R/var/cache/apt/archives"
  cp -an "$CACHE_DIR/debs/." "$R/var/cache/apt/archives/" 2>/dev/null || true
  echo "预置缓存: $(ls "$CACHE_DIR/debs" | wc -l) 个文件"
fi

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

# 构建后把 archives 回写缓存目录（供 CI actions/cache 保存，下次直接命中）
if [ -n "${CACHE_DIR:-}" ]; then
  mkdir -p "$CACHE_DIR/debs"
  cp -an "$R/var/cache/apt/archives/." "$CACHE_DIR/debs/" 2>/dev/null || true
  echo "回写缓存: $(ls "$CACHE_DIR/debs"/*.deb 2>/dev/null | wc -l) 个 deb"
fi

echo "完成：$(grep -c 'install ok installed' "$R/var/lib/dpkg/status") 个包已安装"
