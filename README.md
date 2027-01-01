# KDEOS for OnePlus 6T

在 **OnePlus 6T (fajita)** 上运行纯净的 **Debian 13 (trixie) + KDE Plasma Mobile** 的可复现构建工程。

不依赖任何第三方发行版镜像（无 wlai / DenialOS / FEX / Droidloom），全部组件来自：

- **内核**：主线 v7.3.7 + 本仓库 `kernel/patches/` 补丁，CI 从源码构建（KDE Mobile 所需硬件逐项核对，见 [docs/drivers.md](docs/drivers.md)）
- **用户态**：Debian 13 官方源 `debootstrap` + `plasma-mobile` 全家桶
- **boot**：标准 Android boot image（header v1），gzip Image + 追加 fajita DTB + 极简 initramfs

```
┌─────────────────────────── boot 分区 ───────────────────────────┐
│ mkbootimg header v1 + cmdline "rdinit=/init ..."                │
│ ├── kernel.gz-dtb   Linux 7.3.7-sdm845 + sdm845-oneplus-fajita  │
│ └── ramdisk.cpio.gz busybox 静态 /init：找 ext4 卷标 userdata    │
└─────────────────────────────┬───────────────────────────────────┘
                              └ switch_root → userdata 分区 (raw ext4)
┌─────────────────────────── userdata 分区 ───────────────────────┐
│ Debian 13 trixie arm64                                          │
│ ├── plasma-mobile（KWin Wayland 手机外壳 + maliit 中文键盘）     │
│ ├── 高通手机栈 rmtfs / qrtr / hexagonrpcd / tqftpserv           │
│ └── 首次开机自动 resize2fs 扩满分区                              │
└──────────────────────────────────────────────────────────────────┘
```

## 产物

| 文件 | 说明 |
|---|---|
| `boot-op6t-debian13-userdata.img` | boot 镜像（13 MiB，刷 boot_b） |
| `userdata-plasma-mobile.img` | raw ext4 rootfs 镜像（Artifact 附件；首次开机自动扩容） |
| `userdata-plasma-mobile.img.gz` | 上一行的 gzip 压缩版（Release 附件——Release 单文件上限 2 GiB，原图 ~4.3 GiB 超限，刷机前 `gzip -d` 解压） |
| `SHA256SUMS` | 校验值 |

## 刷机

```sh
# Release 下载的 userdata 需先解压：gzip -d userdata-plasma-mobile.img.gz
fastboot flash boot_b      /path/to/boot-op6t-debian13-userdata.img
fastboot flash userdata    /path/to/userdata-plasma-mobile.img
fastboot set_active b
fastboot reboot
```

> ⚠️ 会清空 userdata 分区（含原安卓数据），请先备份。
> boot 与 userdata 需配套：boot 的 `/init` 通过 ext4 卷标 `LABEL=userdata` 找根分区。

## 本地构建

宿主机需要：`debootstrap`、`qemu-user-static`（x86_64 上跑 aarch64）、`e2fsprogs`。

```sh
# rootfs（debootstrap 从零生成）
scripts/01-bootstrap-rootfs.sh   # debootstrap Debian 13 arm64
scripts/02-install-plasma.sh     # 安装 Plasma Mobile 全家桶（最耗时）
scripts/03-configure.sh          # 账号/中文/自启/扩容服务/输入法
scripts/04-pack-userdata.sh      # mkfs.ext4 -d 打包 raw ext4 userdata

# boot（全部从源码）
kernel/build-kernel.sh out       # kernel.org 主线 + patches/ + 固定 config → deb + kernel.gz-dtb
boot/build-initramfs.sh <固件deb> ramdisk.cpio.gz   # 仓库源码 initramfs + busybox 静态
boot/build-boot.sh out/kernel.gz-dtb ramdisk.cpio.gz boot.img
```

内核从源码构建的完整说明（补丁清单、升级内核版本的方法）见
[kernel/README.md](kernel/README.md)；boot 镜像逐字节组成见
[docs/BOOT-COMPOSITION.md](docs/BOOT-COMPOSITION.md)。

CI（GitHub Actions，`ubuntu-24.04-arm` 原生 ARM 运行器）每夜自动执行以上全流程：
内核、initramfs、rootfs 均从源码/零起点构建，唯一例外是固件 blob（专有二进制，无法编译）。

## 默认账号

| 账号 | 密码 |
|---|---|
| `root` | `6` |
| `user`（uid 1000，桌面会话） | `6` |

## 特性

- ✅ Plasma Mobile 原生手机外壳（单应用全屏、手势导航）
- ✅ maliit 屏幕键盘自带拼音（libpinyin），开箱即用中文
- ✅ 四软件源（阿里云 / 中科大 / 清华 / 官方）+ 公共 DNS
- ✅ systemd-timesyncd 自动校时（国内 NTP 优先）
- ✅ synaptic + flatpak/Flathub 软件管理
- ✅ 传感器栈：SLPI DSP（slpi.mbn + 设备提取的传感器注册表）+ hexagonrpcd-sdsp + libssc/iio-sensor-proxy（自动旋转/亮度/距离，待真机验证）
- ❌ 不含 Android 容器 / waydroid / FEX / 任何转译层

## 已知限制

- GPU 加速依赖 mesa freedreno + Adreno 630 固件（镜像已含），部分 Vulkan 特性不完整
- 蜂窝通话/VoLTE 需要额外调试（modem 栈已装但未做端到端验证）
- 内核为自编译主线（非 postmarketOS 官方构建），模块与固件随镜像发布

## 文档

- [BOOT-COMPOSITION.md](docs/BOOT-COMPOSITION.md) — boot 镜像逐字节组成、重建命令、已知坑
- [drivers.md](docs/drivers.md) — Plasma Mobile ↔ 内核模块 ↔ 固件 ↔ 用户态 适配核对表

## 许可

MIT（本项目构建脚本）。内核与 Debian 软件包遵循各自上游许可。
