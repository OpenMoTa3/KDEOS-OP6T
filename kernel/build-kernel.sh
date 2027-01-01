#!/usr/bin/env bash
# KDEOS for OnePlus 6T — 内核从源码构建并打包 deb
#
# 流程: kernel.org 主线 tarball + kernel/patches/*.patch + kernel/config-sdm845-fajita.config
#       → 构建 Image.gz / DTB / modules → 打包 linux-image deb + kernel.gz-dtb（boot.img 输入）
#
# 用法: bash kernel/build-kernel.sh <输出目录>
# 环境变量:
#   KERNEL_VERSION   内核版本（默认 7.3.7，与 config 及补丁基线一致）
#   DEB_REVISION     deb 修订号（默认 $GITHUB_RUN_NUMBER 或 1）
set -euo pipefail

KERNEL_VERSION="${KERNEL_VERSION:-7.3.7}"
DEB_REVISION="${DEB_REVISION:-${GITHUB_RUN_NUMBER:-1}}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-kernel-out}"
WORK_DIR="$PWD/kernel-src"
TARBALL_URL="https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-${KERNEL_VERSION}.tar.xz"

mkdir -p "$OUT_DIR" "$WORK_DIR"
# 转绝对路径：脚本后续会 cd 进内核源码树打包，相对路径会解析错位置
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
cd "$WORK_DIR"

# ── 1. 下载主线源码（CI 用 actions/cache 缓存 tarball）────────────
if [ ! -f "linux-${KERNEL_VERSION}.tar.xz" ]; then
    echo "[kernel] downloading $TARBALL_URL"
    curl -fL --retry 3 -o "linux-${KERNEL_VERSION}.tar.xz" "$TARBALL_URL"
fi
if [ ! -d "linux-${KERNEL_VERSION}" ]; then
    tar -xf "linux-${KERNEL_VERSION}.tar.xz"
fi
cd "linux-${KERNEL_VERSION}"

# ── 2. 应用仓库维护的 sdm845/OnePlus 补丁 ─────────────────────────
for p in "$REPO_ROOT"/kernel/patches/*.patch; do
    echo "[kernel] applying $(basename "$p")"
    patch -p1 --forward < "$p"
done

# ── 3. 配置（固定最终 config，olddefconfig 吸收 Kconfig 变更）─────
cp "$REPO_ROOT/kernel/config-sdm845-fajita.config" .config
make ARCH=arm64 olddefconfig

# ── 4. 构建 ───────────────────────────────────────────────────────
make -j"$(nproc)" Image.gz dtbs modules

RELEASE="$(make -s ARCH=arm64 kernelrelease)"   # 7.3.7-sdm845
echo "[kernel] release: $RELEASE"

# ── 5. 打包 deb（布局与既有 linux-image 包一致）──────────────────
STAGE="$WORK_DIR/deb-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/DEBIAN" \
         "$STAGE/boot" \
         "$STAGE/usr/lib/linux-image-$RELEASE/qcom" \
         "$STAGE/lib/modules"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: linux-image-$RELEASE
Version: $RELEASE-$DEB_REVISION
Architecture: arm64
Maintainer: KDEOS for OnePlus 6T <root@localhost>
Depends: kmod
Section: kernel
Priority: optional
Description: Linux $RELEASE for Qualcomm SDM845 (OnePlus 6T / fajita)
 Built from pristine kernel.org v$KERNEL_VERSION source plus the
 patches in kernel/patches/ and the pinned config in kernel/.
EOF

cat > "$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ] && [ -x /sbin/depmod ]; then
    /sbin/depmod -a "$2" 2>/dev/null || true
fi
EOF
chmod 755 "$STAGE/DEBIAN/postinst"

# 内核本体 / System.map / 配置
cp arch/arm64/boot/Image.gz "$STAGE/boot/vmlinuz-$RELEASE"
cp System.map "$STAGE/boot/System.map-$RELEASE"
cp .config "$STAGE/boot/config-$RELEASE"

# 全部 qcom 设备树
find arch/arm64/boot/dts/qcom -maxdepth 1 -name '*.dtb' \
    -exec cp {} "$STAGE/usr/lib/linux-image-$RELEASE/qcom/" \;

# 模块
make ARCH=arm64 INSTALL_MOD_PATH="$STAGE" modules_install
rm -f "$STAGE/lib/modules/$RELEASE/build" "$STAGE/lib/modules/$RELEASE/source"

DEB="$OUT_DIR/linux-image-${RELEASE}_${RELEASE}-${DEB_REVISION}_arm64.deb"
dpkg-deb --build "$STAGE" "$DEB" > /dev/null
echo "[kernel] built $DEB"

# ── 6. kernel.gz-dtb（boot.img 的 kernel 段 = gzip Image + 追加 DTB）──
DTB="arch/arm64/boot/dts/qcom/sdm845-oneplus-fajita.dtb"
cat arch/arm64/boot/Image.gz "$DTB" > "$OUT_DIR/kernel.gz-dtb"
echo "[kernel] built $OUT_DIR/kernel.gz-dtb (Image.gz + fajita.dtb)"

ls -la "$OUT_DIR"
