#!/usr/bin/env bash
# KDEOS for OnePlus 6T — 从仓库源码打包 initramfs（ramdisk.cpio.gz）
#
# 内容: /init（本目录源码） + /bin/busybox（静态链接，运行时获取）
#       + GPU 早期固件 3 个小文件（从 firmware-oneplus-sdm845 deb 提取）
# 旧镜像里的 op6t-driver-test / gui-autostart 钩子已彻底移除。
#
# 用法: bash boot/build-initramfs.sh <firmware-deb> <输出文件>
set -euo pipefail

FW_DEB="${1:?usage: build-initramfs.sh <firmware-deb> <output>}"
OUT="${2:?usage: build-initramfs.sh <firmware-deb> <output>}"
SRC_DIR="$(cd "$(dirname "$0")/initramfs" && pwd)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# ── 1. busybox 静态二进制（宿主为 arm64 时 apt-get download 即可）──
if [ ! -x /bin/busybox ] || ! file /bin/busybox 2>/dev/null | grep -q 'statically linked'; then
    echo "[initramfs] fetching static busybox"
    ( cd "$WORK" && apt-get download busybox-static >/dev/null 2>&1 \
        && dpkg-deb -x busybox-static_*.deb "$WORK/bb" )
    cp "$WORK"/bb/bin/busybox "$WORK/busybox"
else
    cp /bin/busybox "$WORK/busybox"
fi
file "$WORK/busybox" | grep -q 'statically linked' \
    || { echo "[initramfs] ERROR: busybox is not static"; exit 1; }

# ── 2. GPU 早期固件（a630_gmu / a630_sqe / a630_zap）───────────────
dpkg-deb -x "$FW_DEB" "$WORK/fw"
FW_SRC="$WORK/fw/lib/firmware"
mkdir -p "$WORK/rd/lib/firmware/qcom/sdm845/OnePlus/enchilada"
cp "$FW_SRC/qcom/a630_gmu.bin" "$WORK/rd/lib/firmware/qcom/"
cp "$FW_SRC/qcom/a630_sqe.fw"  "$WORK/rd/lib/firmware/qcom/"
cp "$FW_SRC/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn" \
   "$WORK/rd/lib/firmware/qcom/sdm845/OnePlus/enchilada/"

# ── 3. 组装 cpio（root 属主，gzip）────────────────────────────────
mkdir -p "$WORK/rd/bin"
cp "$WORK/busybox" "$WORK/rd/bin/busybox"
cp "$SRC_DIR/init" "$WORK/rd/init"
chmod 755 "$WORK/rd/init" "$WORK/rd/bin/busybox"

( cd "$WORK/rd" && find . | LC_ALL=C sort | \
    cpio -o -H newc --owner root:root 2>/dev/null | gzip -9 ) > "$OUT"

ls -la "$OUT"
echo "[initramfs] built $OUT"
