# Plasma Mobile ↔ 硬件适配核对表（OnePlus 6T / sdm845 / fajita）

本文记录 KDEOS 镜像中「桌面需求 → 内核驱动 → 固件 → 用户态」的逐项核对结论。
内核版本 `7.3.7-sdm845`（主线 + fajita 设备树），固件包 `firmware-oneplus-sdm845`。

| Plasma Mobile 需要 | 内核（config 项） | 固件（firmware deb） | 用户态（Debian 13 官方源） |
|---|---|---|---|
| 屏幕显示 (KWin Wayland) | `CONFIG_DRM_MSM=y` 全套 DPU/DSI；6T 三星屏 `DRM_PANEL_SAMSUNG_S6E3FC2X01=y`、`S6E3FC2X01` 面板内置 | — | `kwin-wayland`（plasma-workspace 依赖自动拉入） |
| 虚拟终端（plasma-mobile.service 要求 /dev/tty0、tty7） | `CONFIG_VT=y`、`VT_CONSOLE=y`、`FRAMEBUFFER_CONSOLE=y` | — | systemd 单元 `plasma-mobile.service`（User=1000，TTY7） |
| GPU 加速 (Adreno 630) | msm 内置 | `a630_gmu.bin` / `a630_sqe.fw` / `a630_zap.mbn` | `mesa-vulkan-drivers` + `libgl1-mesa-dri`（freedreno） |
| 触摸屏 | `TOUCHSCREEN_GOODIX=m` 等模块 | — | libinput（kwin 依赖自带） |
| WiFi (WCN3990) | ath10k PCI | `ath10k/WCN3990/hw1.0/{board-2,firmware-5,wlanmdsp}` | `network-manager` + `plasma-nm` |
| 蓝牙 (QCA) | `BT_HCIUART_QCA=y`、`BT_QCA=m` | `qca/crbtfw21.tlv` / `crnv21.bin` | `bluedevil` |
| 音频 (WSA881X 扬声器) | `SND_SOC_SDM845=y`、`SND_SOC_WSA881X=m` | `tfa98xx.cnt` | `pipewire` / `wireplumber` / `plasma-pa` / `callaudiod` |
| 传感器（自动旋转/亮度/距离） | `CONFIG_QCOM_FASTRPC=m` + SLPI PAS（`slpi_pas`，固件 `slpi.mbn`）；SDM845 传感器在 SLPI DSP 内，非普通 I2C IIO | `slpi.mbn` + **传感器注册表**（`firmware/sensor-registry/`，从设备 vendor 分区提取，装到 `/usr/share/qcom/sensors/`） | `iio-sensor-proxy`（3.9，依赖 `libssc` 自动拉入）+ `hexagonrpcd-sdsp.service`（`-s` 传感器模式，向 SLPI 提供注册表）+ `qrtr-tools` |
| 触觉反馈 / LED | `INPUT_UINPUT=m`、`LEDS_QCOM_*` | — | `feedbackd` + `hfd-service` |
| 蜂窝 modem（通话/流量） | `QRTR=m`、`QCOM_GLINK/RMTFS_MEM/PDR` 等 | `adsp.mbn` / `cdsp.mbn` / `modem` 系列 | `modemmanager` + `rmtfs` + `qrtr-tools` + `hexagonrpcd` + `tqftpserv` |
| 电源/充电 | `CHARGER_QCOM_SMB2=y`、`BATTERY_BQ27XXX=y` | — | `powerdevil` / `upower` |
| 中文输入 | — | — | `maliit-keyboard` 自带 `libpinyin15`（拼音）/`libchewing3`，开箱即用；**无需 fcitx/中州韵** |
| 中文字体 | — | — | `fonts-noto-cjk`（无包依赖它，必须显式安装） |

## 结论

内核与固件对 Plasma Mobile 硬件覆盖完整，**不需要打补丁或换内核**；Debian 13 官方源的高通手机栈守护进程齐全。

## 注意事项

1. **固件路径**：DSP 固件使用 postmarketOS 约定的 `qcom/sdm845/OnePlus/enchilada/` 路径，fajita 与 enchilada 固件通用。
2. **maliit 是 Qt5 组件**（`libqt5*`），与 Plasma 的 Qt6 混装由 Debian 打包解决，正常。
3. **不要给 plasma-mobile.service 加 `QT_IM_MODULE=fcitx`** 之类的环境变量——KWin Wayland 下文字输入走 text-input 协议，强设 IM 模块会让屏幕键盘失效。
4. **binder/ashmem**：主线内核未开（无 Android 容器需求），waydroid 类方案无法直接使用。
5. **传感器注册表**是专有的设备提取文件（`firmware/sensor-registry/`，378 个 json/conf），无法从源码构建；hexagonrpcd（Debian 0.3.2）在 fajita DT（compatible `oneplus,fajita`）下自动寻路失败，走默认根 `/usr/share/qcom/sensors/`，脚本按此路径安装并留了设备目录软链兼容。传感器功能需真机验证（`monitor-sensor`），SLPI 由 `hexagonrpcd-sdsp.service`（`/dev/fastrpc-sdsp`）驱动。
