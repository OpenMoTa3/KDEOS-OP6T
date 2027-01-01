#!/usr/bin/env bash
# KDEOS for OnePlus 6T — 组装 boot.img
#
# boot.img = mkbootimg( kernel.gz-dtb + ramdisk.cpio.gz )
# kernel.gz-dtb 由 kernel/build-kernel.sh 产出（gzip Image + 追加 fajita.dtb）
# ramdisk.cpio.gz 由 boot/build-initramfs.sh 产出
#
# 用法: bash boot/build-boot.sh <kernel.gz-dtb> <ramdisk.cpio.gz> <输出 boot.img>
set -euo pipefail

K_GZ_DTB="${1:?usage: build-boot.sh <kernel.gz-dtb> <ramdisk.cpio.gz> <output.img>}"
RAMDISK="${2:?usage: build-boot.sh <kernel.gz-dtb> <ramdisk.cpio.gz> <output.img>}"
OUT_IMG="${3:?usage: build-boot.sh <kernel.gz-dtb> <ramdisk.cpio.gz> <output.img>}"

TOOL_DIR="$(cd "$(dirname "$0")" && pwd)"

python3 "$TOOL_DIR/tools/mkbootimg.py" \
  --kernel  "$K_GZ_DTB" \
  --ramdisk "$RAMDISK" \
  --cmdline "rdinit=/init console=tty0 loglevel=7 rootwait clk_ignore_unused pd_ignore_unused fbcon=font:TER16x32" \
  --base 0x80000000 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
  --tags_offset 0x00000100 --pagesize 4096 --header_version 1 \
  -o "$OUT_IMG"

sha256sum "$OUT_IMG"
echo "[boot] built $OUT_IMG"
