# 刷机指南

## 前置条件

- OnePlus 6T 已解锁 bootloader
- 可进入 fastboot 模式（关机后按住 音量下 + 电源，或 `adb reboot bootloader`）
- ⚠️ 刷 userdata 会清空手机所有数据

## 步骤

```sh
fastboot flash boot_b    boot-op6t-debian13-userdata.img
fastboot flash userdata  userdata-plasma-mobile.img
fastboot set_active b
fastboot reboot
```

首次开机较慢（rootfs 扩容 + systemd 首次生成），耐心等待进入 Plasma Mobile 锁屏。

## 账号

| 账号 | 密码 |
|---|---|
| root | 6 |
| user | 6 |

## 恢复安卓

线刷官方 OxygenOS 完整包（含 boot_a/boot_b + userdata）即可完全恢复，请使用一加官方救砖工具或 9008 线刷。
