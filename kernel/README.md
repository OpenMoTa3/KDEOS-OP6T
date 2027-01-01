# 内核：从源码构建

CI 每次构建都用 **kernel.org 主线 tarball + 本仓库补丁 + 固定 config** 从零编译，不使用任何预编译内核产物。

## 组成

| 文件 | 说明 |
|---|---|
| `build-kernel.sh` | 一键构建：下载源码 → 按序打补丁 → olddefconfig → 编译 → 打包 deb + kernel.gz-dtb |
| `config-sdm845-fajita.config` | 固定的最终内核 config（与已发布 7.3.7-sdm845 内核逐项一致），改配置直接编辑此文件 |
| `patches/0000-sdm845-mainline-baseline.patch` | 基线层：sdm845-mainline 社区补丁集（160 个文件：SDM845/SDM660 平台 DTS、面板驱动、head.S 等），即主线 7.3.7 → 出厂内核基线的差量 |
| `patches/0100-arm64-dts-sdm845-oneplus.patch` | DTS：sdm845.dtsi、oneplus-common、enchilada、fajita |
| `patches/0110-drm-msm-sdm845-fixes.patch` | DRM msm：a6xx_gmu、dpu_crtc、DSI 10nm PHY |
| `patches/0120-remoteproc-q6v5-fixes.patch` | remoteproc：q6v5_mss、q6v5_pas、remoteproc_core |
| `patches/0130-sdm845-misc-fixes.patch` | slimbus、soundwire、TCPM pdphy、qrtr ns、wcd934x |

补丁链验证：在 kernel.org 纯净 v7.3.7 tarball 上按序应用全部补丁，
结果与出过 7.3.7-sdm845 内核 deb 的源码树逐文件一致。
（注意：源码里 `scripts/dtc/include-prefixes` 是指向 `arch/arm64/boot/dts` 的符号链接，
生成基线补丁时必须用 `diff --no-dereference`，否则会经链接路径重复打补丁。）

## 版本升级方法

1. 改 `KERNEL_VERSION`（workflow env 与 `build-kernel.sh` 默认值）
2. 重新下载源码后 `make ARCH=arm64 olddefconfig` 用 `config-sdm845-fajita.config` 吸收 Kconfig 变更，把新 `.config` 回填到本目录
3. 检查补丁是否仍适用，失效部分从新内核重做
4. 产物版本号 `7.3.7-sdm845-<CI run 号>` 自动递增，rootfs 内 `dpkg -i` 可直接升级

## 产物布局（与既有 linux-image deb 一致）

- `/boot/vmlinuz-7.3.7-sdm845`（gzip Image）、`System.map-*`、`config-*`
- `/usr/lib/linux-image-7.3.7-sdm845/qcom/*.dtb`（含 fajita）
- `/lib/modules/7.3.7-sdm845/`
- `kernel.gz-dtb` = `Image.gz + 追加 sdm845-oneplus-fajita.dtb`（boot.img kernel 段）

## 固件（必要组件，无法源码构建）

高通 Adreno/modem/WCN3990 固件是专有 blob，无法编译，仍以
`firmware-oneplus-sdm845` deb（来源 postmarketOS/OnePlus 固件文件集合）发布，
这是整个流水线中唯一非源码构建的组件。
