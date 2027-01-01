#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 1：debootstrap 生成全新 Debian 13 arm64 rootfs
# 用法: sudo bash scripts/01-bootstrap-rootfs.sh [输出目录，默认 ./mobile-rootfs]
set -euo pipefail
NEW="${1:-mobile-rootfs}"
MIRROR="${MIRROR:-https://mirrors.aliyun.com/debian}"

command -v debootstrap >/dev/null || { echo "缺 debootstrap"; exit 1; }
command -v qemu-aarch64-static >/dev/null || { echo "缺 qemu-user-static"; exit 1; }

rm -rf "$NEW"
debootstrap --arch=arm64 --foreign --variant=minbase \
  --include=systemd-sysv,dbus,apt,apt-utils,dpkg,locales,sudo,nano,curl,wget,ca-certificates,iproute2,netbase,kmod,udev,initramfs-tools-core,file,whiptail \
  trixie "$NEW" "$MIRROR"

# proot 第二阶段准备
cp "$(command -v qemu-aarch64-static)" "$NEW/usr/bin/"
mkdir -p "$NEW/etc/apt/apt.conf.d" "$NEW/etc/dpkg/dpkg.cfg.d"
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
printf 'debconf debconf/frontend select Noninteractive\n' \
  | proot -0 -q qemu-aarch64-static -r "$NEW" /usr/bin/debconf-set-selections || true

echo "=== 第二阶段 ==="
DEBOOTSTRAP_DIR=/debootstrap DEBIAN_FRONTEND=noninteractive \
  proot -0 -q qemu-aarch64-static -r "$NEW" /debootstrap/debootstrap --second-stage

echo "完成：$(grep -c 'install ok installed' "$NEW/var/lib/dpkg/status") 个包已配置"
