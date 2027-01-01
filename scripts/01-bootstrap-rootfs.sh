#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 1：debootstrap 生成全新 Debian 13 arm64 rootfs
# 用法: sudo bash scripts/01-bootstrap-rootfs.sh [输出目录，默认 ./mobile-rootfs]
set -euo pipefail
NEW="${1:-mobile-rootfs}"
MIRROR="${MIRROR:-https://mirrors.aliyun.com/debian}"

command -v debootstrap >/dev/null || { echo "缺 debootstrap"; exit 1; }
NATIVE=0
if [ "$(uname -m)" = "aarch64" ]; then
  NATIVE=1   # GitHub ubuntu-24.04-arm 原生运行器
else
  command -v qemu-aarch64-static >/dev/null || { echo "缺 qemu-user-static"; exit 1; }
fi
# CI 运行器默认非 root，需 sudo；本地 root 时为空
SUDO=""
[ "$(id -u)" != 0 ] && SUDO="sudo"

rm -rf "$NEW"
$SUDO debootstrap --arch=arm64 --foreign --variant=minbase \
  --include=systemd-sysv,dbus,apt,apt-utils,dpkg,locales,sudo,nano,curl,wget,ca-certificates,iproute2,netbase,kmod,udev,initramfs-tools-core,file,whiptail \
  trixie "$NEW" "$MIRROR"
$SUDO chown -R "$(id -u):$(id -g)" "$NEW"

# 第二阶段准备（跨架构时才需要 qemu；GitHub ubuntu-arm 原生运行器直接跳过）
mkdir -p "$NEW/etc/apt/apt.conf.d" "$NEW/etc/dpkg/dpkg.cfg.d"
if command -v qemu-aarch64-static >/dev/null 2>&1 && [ "$(uname -m)" != "aarch64" ]; then
  cp "$(command -v qemu-aarch64-static)" "$NEW/usr/bin/"
  QEMU="-q qemu-aarch64-static"
fi
cat > "$NEW/etc/apt/apt.conf.d/99-noninteractive" <<'EOF'
Acquire::Check-Date "false";
Acquire::Check-Valid-Until "false";
Acquire::Languages "none";
Acquire::Retries "2";
Acquire::http::Timeout "25";
APT::Get::Assume-Yes "true";
Dpkg::Use-Pty "false";
Dpkg::Options { "--force-confdef"; "--force-confold"; };
EOF
echo 'path-exclude=/usr/share/man/*' > "$NEW/etc/dpkg/dpkg.cfg.d/99-noman"
if [ "$NATIVE" = 0 ]; then
  printf 'debconf debconf/frontend select Noninteractive\n' \
    | proot -0 -q qemu-aarch64-static -r "$NEW" /usr/bin/debconf-set-selections || true
fi

echo "=== 第二阶段 ==="
if [ "$NATIVE" = 1 ]; then
  # 原生 arm64：直接 chroot，最可靠
  $SUDO mount -t proc proc "$NEW/proc" 2>/dev/null || true
  $SUDO mount --rbind /dev "$NEW/dev" 2>/dev/null || true
  $SUDO mount -t sysfs sys "$NEW/sys" 2>/dev/null || true
  DEBIAN_FRONTEND=noninteractive $SUDO chroot "$NEW" /debootstrap/debootstrap --second-stage
  $SUDO umount -R "$NEW/dev" "$NEW/sys" "$NEW/proc" 2>/dev/null || true
  $SUDO chown -R "$(id -u):$(id -g)" "$NEW" 2>/dev/null || true
else
  # 跨架构：proot + qemu
  DEBOOTSTRAP_DIR=/debootstrap DEBIAN_FRONTEND=noninteractive \
    proot -0 -q qemu-aarch64-static -r "$NEW" /debootstrap/debootstrap --second-stage
fi

echo "完成：$(grep -c 'install ok installed' "$NEW/var/lib/dpkg/status") 个包已配置"
