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

# du 用实际占用（含 4K 块对齐开销），不用表观大小；余量只留 1% + 300M 固定
# 保留（ext4 日志/inode 表开销）：首次开机 op6t-resize-rootfs 会 resize2fs
# 自动扩满 userdata 分区，镜像无需预置大空地，压缩与刷写也更快
BYTES=$(du -s --block-size=1 "$R" | cut -f1)
SZ_MB=$(( BYTES / 1048576 * 101 / 100 + 300 ))   # +1% 余量 + 300M 元数据保留
echo "实际占用 $((BYTES/1048576)) MiB -> 镜像 ${SZ_MB} MiB（+1% 余量 + 300M ext4 日志/inode 元数据，首次开机 resize2fs 自动扩满）"

rm -f "$IMG"
mkfs.ext4 -F -L userdata -m 1 -b 4096 -d "$R" "$IMG" "${SZ_MB}M"
e2fsck -fy "$IMG"

ls -lh "$IMG"
dumpe2fs -h "$IMG" 2>/dev/null | grep -E 'Filesystem volume name|Block count|Filesystem state' || true
echo "SHA256: $(sha256sum "$IMG" | cut -d' ' -f1)"
