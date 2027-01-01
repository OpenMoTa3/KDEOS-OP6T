# OnePlus 6T (fajita) Debian 13 启动镜像（boot）组成详解

> ⚠️ **历史基线文档**：本文记录的是 2027-01-01 手工交付的预编译基线镜像
>（sha256 `6cb3905a…`，ramdisk 里还带着 19.6M 的 op6t-driver-test 遗留）。
> 现在的流水线（`.github/workflows/build.yml`）改为 **CI 从源码全量构建** boot：
> 内核由 kernel.org tarball + `kernel/patches/` 编译，initramfs 源码在 `boot/initramfs/`
>（已去掉 driver-test / gui-autostart，约 1M），组装脚本为 `boot/build-boot.sh`，
> 产出由 `boot/verify-boot.sh` 校验。**新构建的镜像 sha256 不会等于本文档记录的基线值**，
> 本文保留用于理解 boot 结构、头部布局与刷机注意事项。

> 交付文件：`/workspace/op6t-share/boot-op6t-debian13-userdata.img`
> 生成时间：2027-01-01 11:05（内核构建 2027-01-01 09:27）
> 大小：21,774,336 字节（20.77 MiB）
> SHA-256：`6cb3905ac81eb98c93eb29412a21cbcc22b368f4b51de7daf767e6e7bb89328e`
> 配套构建素材包：`boot-op6t-kit-20270101.tar.gz`（与本文件同目录）
>
> 适用机器：OnePlus 6T / fajita（A/B 分区，刷 `boot_b` + `set_active b`）
> 根文件系统：Debian 13 (trixie) arm64，放在 userdata 分区的 raw ext4（卷标 `userdata`）

---

## 1. 启动链路总览

```
ABL / bootloader (fastboot flash boot_b ...)
        │  读取 boot.img（Android boot image header v1）
        ▼
kernel = gzip(Image) + 追加 sdm845-oneplus-fajita.dtb
        │  命令行来自 boot.img header：
        │  rdinit=/init console=tty0 loglevel=7 rootwait clk_ignore_unused pd_ignore_unused fbcon=font:TER16x32
        ▼
initramfs（gzip cpio，/init 为 busybox ash 脚本）
        ├─ mount devtmpfs/proc/sysfs/configfs
        ├─ 配 USB CDC-ACM 串口 gadget（/dev/ttyGS0，主机侧 /dev/ttyACM0 115200 8N1）
        ├─ 扫描 /dev/sd* /dev/mmcblk*：读块设备偏移 1144 处 16 字节，grep "userdata"
        │  （即 ext4 超级块 offset 1024 + 0x78 的 s_volume_name；卷标必须为 userdata）
        ├─ mount -t ext4 -o rw,noatime "$root" /newroot
        ├─ 检查 /newroot/sbin/init，不存在则进入 rescue（串口 shell）
        └─ exec switch_root /newroot /sbin/init  →  systemd
        ▼
userdata 里的 Debian 13 rootfs
        ├─ /sbin/init -> ../lib/systemd/systemd
        ├─ /etc/fstab: LABEL=userdata  /  ext4  defaults,noatime  0  1
        ├─ 内核模块在 rootfs：/usr/lib/modules/7.3.7-sdm845（不在 boot.img 里！）
        └─ 首次开机由 op6t-resize-rootfs.service 执行 resize2fs 扩满 userdata 分区
```

**关键点：boot.img 只含“内核 + 设备树 + 最小 initramfs”，不含任何模块、固件主体或系统文件。**
升级内核时若只刷 boot，必须同步更新 userdata 里的 `/usr/lib/modules/7.3.7-sdm845`，否则模块 ABI 不匹配。

---

## 2. boot.img 头部与布局（header v1）

| 字段 | 值 |
|---|---|
| magic | `ANDROID!` |
| header_version | `1`（header 大小 1648 字节） |
| kernel_size | 12,841,760 |
| kernel load address | `0x80008000`（base `0x80000000` + kernel_offset `0x00008000`） |
| ramdisk_size | 8,922,553 |
| ramdisk load address | `0x81000000`（base + ramdisk_offset `0x01000000`） |
| second / recovery dtbo | 0 |
| tags load address | `0x80000100`（base + tags_offset `0x00000100`） |
| page_size | `4096` |
| os_version / patch_level | 未设置（0） |
| cmdline | `rdinit=/init console=tty0 loglevel=7 rootwait clk_ignore_unused pd_ignore_unused fbcon=font:TER16x32` |

布局（4096 对齐）：

```
0x00000000  1 page      boot header (1648 B, 剩余补零)
0x00001000  ceil(12841760/4096)=3136 pages   kernel (gzip Image + 追加 DTB)
            12845056 B
之后        ceil(8922553/4096)=2179 pages    ramdisk (gzip cpio)
            8925184 B
总计 = 4096 + 12845056 + 8925184 = 21,774,336 B ✓
```

（mkbootimg 自动按 page_size 对齐；末尾不足一页补零。）

---

## 3. 内核部分（kernel，12,841,760 B）

- 文件：`boot-inspect/kernel` / `components/kernel.gz-dtb`
- SHA-256：`fdd896bbbd56bc1c01f39bf4bd4e77bb392c4a00eb414a6e8d19003adfd1ae6e`
- 组成：`gzip(Image)`（12,719,752 B，sha256 `5fab0ac537eaf05f12750953f78fea191af7b41620cfdb9311c271e9950434c9`）
  **+ 末尾追加 DTB**（122,008 B） = 12,841,760 B。
- 解压后 Image 大小：37,853,696 B。
- 版本串：`Linux version 7.3.7-sdm845 (root@cubebox-) (aarch64-linux-gnu-gcc ... 13.3.0) #2 SMP PREEMPT Fri Jan 1 09:27:18 CST 2027`
- `CONFIG_LOCALVERSION="-sdm845"`，模块目录 `/usr/lib/modules/7.3.7-sdm845`。
- 发布包：`/workspace/op6t-share/linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb`
  sha256 `0b02791831d0148a842d6b61709d514f56f87b3aee0d70c8d5da93606b940946`。
- 内嵌配置：`CONFIG_IKCONFIG=y`，可用 `scripts/extract-ikconfig` 从 Image 取出；本包提取副本见 `manifest/kernel.config`（9331 行）。
- 关键配置（从内核内嵌配置实测）：
  - 显示/控制台：`CONFIG_DRM_MSM=y`、`CONFIG_FRAMEBUFFER_CONSOLE=y`、`CONFIG_VT=y`、`CONFIG_VT_CONSOLE=y`
  - 根文件系统：`CONFIG_EXT4_FS=y`、`CONFIG_BLK_DEV_INITRD=y`、`CONFIG_RD_GZIP=y`
  - USB 串口 gadget：`CONFIG_USB_CONFIGFS=y`、`CONFIG_USB_CONFIGFS_ACM=y`
  - 容器网络（历史遗留）：`CONFIG_NF_TABLES=y`、`CONFIG_NF_NAT=y`、`CONFIG_NFT_MASQ=y`、`CONFIG_VETH=y`
  - `CONFIG_CMDLINE=""`（完全靠 boot.img cmdline）
  - `# CONFIG_BINFMT_MISC is not set`

### 3.1 追加的 DTB

- 大小 122,008 B，SHA-256 `4037b340de3b633fcf5d54abd6814a9151c2e0981bdd6c9e701d52aed24dbdc6`
- 根节点：`model = "OnePlus 6T"`，`compatible = "oneplus,fajita"`（`qcom,sdm845` 系列）
- 来源：`linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb` 内的
  `/usr/lib/linux-image-7.3.7-sdm845/qcom/sdm845-oneplus-fajita.dtb`
  （与 `$A/clean/build/arch/arm64/boot/dts/qcom/sdm845-oneplus-fajita.dtb` 完全一致）。
- **坑**：`$A/build-mainline-fajita/arch/arm64/boot/dts/qcom/sdm845-oneplus-fajita.dtb` 是旧构建残留（122,588 B，sha256 `376f315d...`），**不要用**；必须用 deb/rootfs 里那份 122,008 B 的。
- 追加方式：`cat kernel(Image.gz) sdm845-oneplus-fajita.dtb > kernel.gz-dtb`，不能压在一起（DTB 是原始二进制追加在 gzip 流末尾）。

---

## 4. Ramdisk / initramfs（8,922,553 B）

- 文件：`components/ramdisk.cpio.gz`
- 格式：gzip 压缩的 newc cpio（magic `1f8b08`），SHA-256 `0eaf34dce75b3ffb1f649d015ac783ec4dc908afb7ffb175bd0cbca40f4c3eab`
- 解压后：21,678,592 B（cpio 原始数据 42341 个 512B 块）
- 完整文件清单（17 个条目，全部 root:root）：

| 路径 | 大小 | 权限 | 说明 |
|---|---:|---|---|
| `/init` | 4,731 | 755 | busybox ash 启动脚本，sha256 `05c3fee1e2c8bbd74cef6df8b9dd5abd57add94bc84992a660234ed59365624e` |
| `/bin/busybox` | 1,975,064 | 755 | 静态链接 aarch64，BusyBox v1.37.0 (Debian 1:1.37.0-6+b9) |
| `/etc/op6t-gui-autostart.sh` | 1,183 | 644 | 旧 6T 桌面 tty1 自启钩子，只在 rootfs 缺该文件时被复制过去；sha256 `174d8a2694916eb1e6682b3b43d2e11edcbfb87fb34de236eb7cc5a6b63e1aa6` |
| `/opt/op6t-driver-test` | 19,613,552 | 755 | 旧驱动自测二进制，md5 `15b57a9b6c353cfa78ed4a9b634b391e`；init 发现 rootfs 里的 md5 不同才覆盖过去 |
| `/lib/firmware/qcom/a630_gmu.bin` | 32,768 | 644 | Adreno 630 GPU 早期固件 |
| `/lib/firmware/qcom/a630_sqe.fw` | 34,188 | 644 | 同上 |
| `/lib/firmware/qcom/sdm845/OnePlus/enchilada/a630_zap.mbn` | 14,256 | 644 | 同上（路径写的是 enchilada，6/6T 共用） |

> 注意：ramdisk 里 19.6 MB 的 `/opt/op6t-driver-test` 是历史遗留（占 ramdisk 解压体积 90%）。当前用户目标（KDE Plasma Mobile，且不要驱动测试软件）背景下它是冗余的，可删掉该文件及 init 里对应复制块，ramdisk 可缩到约 1 MB 左右；本文档只记录现状，未改动镜像。

### 4.1 `/init` 逻辑（当前镜像内实际版本）

1. `#!/bin/busybox sh`，`PATH=/bin`；挂 `devtmpfs /dev`、`proc /proc`、`sysfs /sys`、`configfs /sys/kernel/config`。
2. `setup_acm_gadget()`：在 configfs 建 USB gadget（idVendor `0x1d6b`、idProduct `0x0104`，字符串 `OP6T-USERDATA` / `OnePlus` / `OnePlus 6T Debian Console`），挂 `acm.usb0` 功能；轮询 `/sys/class/udc/*` 最多 15 秒绑定 UDC，成功打印 `USB ACM gadget bound to ...`，失败打印 `no UDC found`。目的是开机就提供 USB 串口控制台 `/dev/ttyGS0`。
3. `rescue()`：打印 `op6t-init rescue: ...` 到 `/dev/kmsg` 与 `/dev/tty0`，等 `/dev/ttyGS0` 5 秒，若存在就把 busybox sh 绑到串口；否则退回本体 console shell。
4. 找根分区：最多 30 次，每次遍历 `/dev/sd*`、`/dev/mmcblk*`，用
   `dd if=$d bs=1 skip=1144 count=16 | grep -q 'userdata'`
   （ext4 超级块在 1024 字节，`s_volume_name` 在超级块 +120 = 1144，16 字节）。找到后 `msg "root filesystem candidate: $root"`。
   - **因此 userdata 镜像 ext4 卷标必须是 `userdata`**，且 rootfs 的 `/etc/fstab` 也要写 `LABEL=userdata`。
5. `mount -t ext4 -o rw,noatime "$root" /newroot`，失败进 rescue。
6. 在 tty0 打印 Debian 13 / 根设备 / 串口提示；检查 `/newroot/sbin/init` 可执行，缺失则 rescue（提示重刷 userdata）。
7. 兼容旧桌面：若 `/newroot/etc/profile.d/zz-op6t-gui-autostart.sh` 不存在且 ramdisk 有 `/etc/op6t-gui-autostart.sh`，则复制并 chmod 755；**已存在则绝不覆盖**。
8. 若 `/opt/op6t-driver-test` 与 `/newroot/usr/bin/op6t-driver-test` 的 md5 不同，则覆盖后者并 `chmod 755`、`sync`。
9. 删除 `/newroot/var/lib/.op6t-bootdiag-done`；`exec switch_root /newroot /sbin/init`。

> **源码目录一致性提醒**：`$A/op6t-debian13-userdata/initramfs/` 是旧版源码（init 里找的是 `op6t-root` 卷标，且没有 `userdata`），**已过期，不可作为当前 init 源码**。
> 当前镜像对应的正确源码树在 `$A/boot-repack-userdata/rd/`（其 init 与镜像内逐字节相同），或从镜像 `unpack_bootimg` 后解 ramdisk 得到的 `boot-inspect/rd/`。本 kit 里 `rootfs-ramdisk/init` 即当前版本。
> 另：`$A/op6t-debian13-userdata/rootfs/etc/fstab` 也还是旧 `LABEL=op6t-root`；当前可用 rootfs 副本见 `$A/plasma-rootfs/etc/fstab`（已是 `LABEL=userdata`）。

---

## 5. 重建命令（从素材包完整复现）

素材包解压后目录（示例 `kit/`）内含 `components/kernel.gz-dtb`、`components/ramdisk.cpio.gz`、`tools/mkbootimg.py`、`tools/bootimg.py`、`tools/gki/*`。

```sh
python3 kit/tools/mkbootimg.py \
  --kernel  kit/components/kernel.gz-dtb \
  --ramdisk kit/components/ramdisk.cpio.gz \
  --cmdline "rdinit=/init console=tty0 loglevel=7 rootwait clk_ignore_unused pd_ignore_unused fbcon=font:TER16x32" \
  --base 0x80000000 --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
  --tags_offset 0x00000100 --pagesize 4096 --header_version 1 \
  -o boot-op6t-debian13-userdata.img
```

校验：

```sh
sha256sum boot-op6t-debian13-userdata.img
# 6cb3905ac81eb98c93eb29412a21cbcc22b368f4b51de7daf767e6e7bb89328e
```

（注：mkbootimg 输出确定性；只要输入与参数相同，重建镜像 sha256 应一致。若 gzip mtime 不同则 ramdisk 不同，用包内现成 `ramdisk.cpio.gz` 即可。）

如需从内核 deb 重做 `kernel.gz-dtb`：

```sh
dpkg-deb -x linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb /tmp/li
# 内核 Image.gz 由该 deb 的 /boot/vmlinuz-7.3.7-sdm845 或构建树取得；
# 压缩后的 Image.gz + /tmp/li/usr/lib/linux-image-7.3.7-sdm845/qcom/sdm845-oneplus-fajita.dtb 拼接
# 注意用 deb 内 122008 字节的 fajita dtb，不要用旧 build-mainline 树里的 122588 字节版
```

---

## 6. 刷写与分区

```sh
# 传文件到手机（OnTouch 时 OTG/fastboot 超时，建议先拷到手机 Download 再重启到 bootloader）
fastboot flash boot_b boot-op6t-debian13-userdata.img
fastboot flash userdata <userdata 镜像>      # raw ext4，卷标 userdata
fastboot set_active b
fastboot reboot
```

- 只能刷 `boot_b` 并激活 b（a 分区可保留原厂/旧系统做退路）。
- userdata 镜像必须是 raw ext4（**不要** `img2simg` 转 Android sparse），卷标 `userdata`，fstab 里 `LABEL=userdata`。
- boot 与 userdata 的匹配关系：boot 内核 7.3.7-sdm845-10 ↔ userdata `/usr/lib/modules/7.3.7-sdm845` 必须同版；boot 的 init 只依赖卷标 `userdata` + `/sbin/init`。

---

## 7. rootfs 侧依赖（新 AI 接手时先核对）

| 项 | 要求 |
|---|---|
| 根分区 | raw ext4，`e2label <img> userdata`，分区表无需改（userdata 分区整块刷入） |
| `/etc/fstab` | `LABEL=userdata  /  ext4  defaults,noatime  0  1` |
| `/sbin/init` | 指向 `../lib/systemd/systemd` |
| 内核模块 | `/usr/lib/modules/7.3.7-sdm845/`（与内核同版本，含 nftables/veth 等 `=y` 模块可不依赖，但其余驱动模块必须匹配） |
| 固件 | 主体在 rootfs `/lib/firmware`（GPU 启动早期的 3 个小文件在已 ramdisk 中） |
| 首次开机 | `op6t-resize-rootfs.service` 对根分区 `resize2fs` 扩满整块 userdata |

---

## 8. 关键素材位置（沙箱内）

| 路径 | 内容 |
|---|---|
| `/workspace/op6t-share/boot-op6t-debian13-userdata.img` | 最终交付 boot 镜像（sha256 `6cb3905a...`） |
| `$A/boot-nft/boot-fixed.img` | 同一文件（sha256 相同），`boot-nft/kernel.gz-dtb`、`boot-nft/ramdisk.cpio.gz` 为构建输入 |
| `$A/boot-repack-userdata/rd/` | 当前 init 的正确源码树（与镜像一致） |
| `$A/boot-inspect/`（本次新生成） | `unpack_bootimg` 解包结果：`kernel`、`ramdisk`、`rd/`、`appended.dtb`、`kernel.config`、`rd/init` |
| `$A/tools/mkbootimg.py`、`unpack_bootimg.py`、`bootimg.py`、`gki/` | 打包/解包工具 |
| `/workspace/op6t-share/linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb` | 内核 deb（含 DTB、模块、Image.gz） |
| `$A/clean/build/arch/arm64/boot/dts/qcom/sdm845-oneplus-fajita.dtb` | 与镜像内追加 DTB 相同 |
| `/workspace/op6t-share/BOOT-COMPOSITION.md` | 本说明 |

> 同目录下 `README-denial-debian13.md`、`README-wlai.md` 等是更早的 Denial / WLAI 方案说明，部分内容（Droidloom、Denial 桌面、已删除的 userdata-denial 镜像）已过时；以本文件描述 boot 现状为准。

---

## 9. 校验记录（2027-01-01）

| 对象 | 值 |
|---|---|
| boot.img | `6cb3905ac81eb98c93eb29412a21cbcc22b368f4b51de7daf767e6e7bb89328e` |
| kernel.gz-dtb | `fdd896bbbd56bc1c01f39bf4bd4e77bb392c4a00eb414a6e8d19003adfd1ae6e` |
| kernel gzip 段 | `5fab0ac537eaf05f12750953f78fea191af7b41620cfdb9311c271e9950434c9` |
| appended DTB | `4037b340de3b633fcf5d54abd6814a9151c2e0981bdd6c9e701d52aed24dbdc6` |
| ramdisk.cpio.gz | `0eaf34dce75b3ffb1f649d015ac783ec4dc908afb7ffb175bd0cbca40f4c3eab` |
| /init | `05c3fee1e2c8bbd74cef6df8b9dd5abd57add94bc84992a660234ed59365624e` |
| /etc/op6t-gui-autostart.sh | `174d8a2694916eb1e6682b3b43d2e11edcbfb87fb34de236eb7cc5a6b63e1aa6` |
