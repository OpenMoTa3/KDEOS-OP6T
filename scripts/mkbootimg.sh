#!/bin/bash
# KDEOS for OnePlus 6T — 从 boot kit 重建 boot 镜像（与官方发布逐字节一致）
# 素材包 boot-op6t-kit-*.tar.gz 结构见 docs/BOOT-COMPOSITION.md
# 用法: bash scripts/mkbootimg.sh [kit目录，默认当前目录]
set -euo pipefail
KIT="${1:-.}"
cd "$KIT"

python3 tools/mkbootimg.py \
  --kernel  components/kernel.gz-dtb \
  --ramdisk components/ramdisk.cpio.gz \
  --cmdline "rdinit=/init console=tty0 loglevel=7 rootwait clk_ignore_unused pd_ignore_unused fbcon=font:TER16x32" \
  --base 0x80000000 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
  --tags_offset 0x00000100 --pagesize 4096 --header_version 1 \
  -o boot-op6t-debian13-userdata.img

sha256sum boot-op6t-debian13-userdata.img
echo "验证: sha256sum -c manifest/SHA256SUMS"
