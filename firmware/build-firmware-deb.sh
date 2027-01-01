#!/usr/bin/env bash
# 从仓库内的固件 blob 树打包 firmware-oneplus-sdm845 deb
#
# 固件 blob（DSP/modem/Wi-Fi/蓝牙/音频校准）是设备专有二进制，无法从源码
# 编译——但打包不再依赖任何外部上传产物：blob 树直接维护在
# firmware/firmware-tree/（与真机 vendor 分区提取内容一致），本脚本现场组 deb。
#
# 用法: bash firmware/build-firmware-deb.sh <输出目录>
# 环境变量:
#   DEB_REVISION  deb 修订号（默认 $GITHUB_RUN_NUMBER 或 1）
set -euo pipefail

DEB_REVISION="${DEB_REVISION:-${GITHUB_RUN_NUMBER:-1}}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TREE="$REPO_ROOT/firmware/firmware-tree"
OUT_DIR="${1:-.}"

[ -d "$TREE/lib/firmware" ] || { echo "error: $TREE/lib/firmware 不存在" >&2; exit 1; }
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

VERSION="$(date +%Y%m%d)"
STAGE="$OUT_DIR/.fw-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/DEBIAN"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: firmware-oneplus-sdm845
Version: $VERSION-$DEB_REVISION
Architecture: all
Maintainer: KDEOS for OnePlus 6T <root@localhost>
Section: non-free/kernel
Priority: optional
Description: Firmware for OnePlus 6 / 6T (SDM845)
 DSP (adsp/cdsp/slpi), modem, IPA, Adreno 630 GPU, WCN3990 Wi-Fi and
 tfa98xx speaker calibration firmware for OnePlus 6/6T.
 Blobs maintained in-repo (firmware/firmware-tree), extracted from
 the device vendor partition; packaged by build-firmware-deb.sh.
EOF

cp -a "$TREE/lib" "$STAGE/lib"
dpkg-deb --build "$STAGE" "$OUT_DIR/firmware-oneplus-sdm845_${VERSION}-${DEB_REVISION}_all.deb" > /dev/null
rm -rf "$STAGE"

DEB="$OUT_DIR"/firmware-oneplus-sdm845_${VERSION}-${DEB_REVISION}_all.deb
echo "[firmware] built $DEB"
ls -la "$DEB"
