#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 1：debootstrap 生成全新 Debian 13 arm64 rootfs
# 用法: sudo bash scripts/01-bootstrap-rootfs.sh [输出目录，默认 ./mobile-rootfs]
# 镜像源：默认在官方源与国内多镜像间测速自动选最快（官方优先）；
#         设 MIRROR 环境变量可强制指定
set -euo pipefail
NEW="${1:-mobile-rootfs}"

# 候选源：官方 CDN 优先，其后腾讯/中科大/清华/阿里
CANDIDATES=(
  https://deb.debian.org/debian
  https://mirrors.cloud.tencent.com/debian
  https://mirrors.ustc.edu.cn/debian
  https://mirrors.tuna.tsinghua.edu.cn/debian
  https://mirrors.aliyun.com/debian
)
COMPONENTS="main,contrib,non-free,non-free-firmware"

MIRROR="${MIRROR:-}"
if [ -z "$MIRROR" ]; then
  echo "=== 镜像测速（dists/trixie/InRelease 下载耗时）==="
  BEST_T=""
  for m in "${CANDIDATES[@]}"; do
    R=$(curl -sS -o /dev/null -w '%{http_code} %{time_total}' --max-time 15 \
      "$m/dists/trixie/InRelease" 2>/dev/null || echo "000 999")
    CODE=${R%% *}; T=${R##* }
    echo "  $m -> HTTP $CODE, ${T}s"
    if [ "$CODE" = "200" ]; then
      if [ -z "$BEST_T" ] || awk "BEGIN{exit !($T < $BEST_T)}"; then
        BEST_T=$T; BEST_M=$m
      fi
    fi
  done
  [ -n "${BEST_M:-}" ] || { echo "所有镜像测速失败，回退官方源"; BEST_M="${CANDIDATES[0]}"; }
  MIRROR="$BEST_M"
fi
echo "使用镜像: $MIRROR (components: $COMPONENTS)"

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
  --components="$COMPONENTS" \
  --include=systemd-sysv,dbus,apt,apt-utils,dpkg,locales,sudo,nano,curl,wget,ca-certificates,iproute2,netbase,kmod,udev,initramfs-tools-core,file,whiptail \
  trixie "$NEW" "$MIRROR"
# 注意：不做 chown -R！chown 会剥掉整棵树的 suid/sgid 位（su/mount 等
# setuid 程序全废）。宿主侧写操作一律加 $SUDO 以 root 身份执行。

# 第二阶段准备（跨架构时才需要 qemu；GitHub ubuntu-arm 原生运行器直接跳过）
$SUDO mkdir -p "$NEW/etc/apt/apt.conf.d" "$NEW/etc/dpkg/dpkg.cfg.d"
if command -v qemu-aarch64-static >/dev/null 2>&1 && [ "$(uname -m)" != "aarch64" ]; then
  $SUDO cp "$(command -v qemu-aarch64-static)" "$NEW/usr/bin/"
  QEMU="-q qemu-aarch64-static"
fi
cat > /tmp/99-noninteractive.conf <<'EOF'
Acquire::Check-Date "false";
Acquire::Check-Valid-Until "false";
Acquire::Languages "none";
Acquire::Retries "2";
Acquire::http::Timeout "25";
APT::Get::Assume-Yes "true";
Dpkg::Use-Pty "false";
Dpkg::Options { "--force-confdef"; "--force-confold"; };
EOF
$SUDO cp /tmp/99-noninteractive.conf "$NEW/etc/apt/apt.conf.d/99-noninteractive"
rm -f /tmp/99-noninteractive.conf
echo 'path-exclude=/usr/share/man/*' | $SUDO tee "$NEW/etc/dpkg/dpkg.cfg.d/99-noman" >/dev/null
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
else
  # 跨架构：proot + qemu
  DEBOOTSTRAP_DIR=/debootstrap DEBIAN_FRONTEND=noninteractive \
    proot -0 -q qemu-aarch64-static -r "$NEW" /debootstrap/debootstrap --second-stage
fi

echo "完成：$(grep -c 'install ok installed' "$NEW/var/lib/dpkg/status") 个包已配置"
