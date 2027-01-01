#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 4：打包 raw ext4 userdata 镜像
# 用法: sudo bash scripts/04-pack-userdata.sh [rootfs目录] [输出镜像]
set -euo pipefail

# du 估算与 mkfs.ext4 -d 都要遍历 rootfs 全部文件（含 /root、*/private 等
# root 专属目录），必须以 root 运行；CI runner 有免密 sudo，直接提权重入
if [ "$(id -u)" != 0 ]; then
  exec sudo -E bash "$0" "$@"
fi

R="${1:-mobile-rootfs}"
IMG="${2:-userdata-plasma-mobile.img}"

BYTES=$(du -sb "$R" | cut -f1)
SZ_MB=$(( BYTES / 1048576 * 115 / 100 + 300 ))   # +15% 余量 + 300M 下限
echo "实际占用 $((BYTES/1048576)) MiB -> 镜像 ${SZ_MB} MiB（首次开机 resize2fs 自动扩满）"

rm -f "$IMG"
mkfs.ext4 -F -L userdata -m 1 -b 4096 -d "$R" "$IMG" "${SZ_MB}M"
e2fsck -fy "$IMG"

ls -lh "$IMG"
dumpe2fs -h "$IMG" 2>/dev/null | grep -E 'Filesystem volume name|Block count|Filesystem state' || true
echo "SHA256: $(sha256sum "$IMG" | cut -d' ' -f1)"
