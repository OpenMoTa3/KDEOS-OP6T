#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 2：安装 Plasma Mobile 全家桶 + 高通手机栈
# 用法: sudo bash scripts/02-install-plasma.sh [rootfs目录] [内核deb] [固件deb]
set -euo pipefail
R="${1:-mobile-rootfs}"
KERNEL_DEB="${2:-/workspace/op6t-share/linux-image-7.3.7-sdm845_7.3.7-sdm845-10_arm64.deb}"
FIRMWARE_DEB="${3:-/workspace/op6t-share/firmware-oneplus-sdm845_20261230-4_all.deb}"
# 在 rootfs 里执行命令：ARM 原生（GitHub ubuntu-24.04-arm / aarch64 主机）直接 chroot，
# 只有本地 x86_64 调试才退回 proot + qemu
SUDO=""
[ "$(id -u)" != 0 ] && SUDO="sudo"
run_in() {
  if [ "$(uname -m)" = "aarch64" ]; then
    DEBIAN_FRONTEND=noninteractive $SUDO chroot "$R" "$@"
  else
    DEBIAN_FRONTEND=noninteractive proot -0 -q qemu-aarch64-static -r "$R" "$@"
  fi
}
mount_guest() {
  # 关键：先把 rootfs 自 bind 成挂载点再挂 /proc——flatpak 部署用的 bwrap
  # 需要修改 / 的挂载传播（make slave），chroot 根目录不是挂载点时会报
  # "bwrap: Failed to make / slave: Invalid argument" 导致所有 Flatpak 装不上
  $SUDO mount --bind "$R" "$R" 2>/dev/null || true
  $SUDO mount -t proc proc "$R/proc" 2>/dev/null || true
  $SUDO mount --rbind /dev "$R/dev" 2>/dev/null || true
  $SUDO mount -t sysfs sys "$R/sys" 2>/dev/null || true
}
umount_guest() {
  $SUDO umount -R "$R/dev" "$R/sys" "$R/proc" 2>/dev/null || true
  # 自 bind 是叠在原目录上的，最后单独卸一层
  $SUDO umount "$R" 2>/dev/null || true
}
mount_guest

# 预置 apt deb 缓存（CI 缓存加速：CACHE_DIR 指向宿主缓存目录）
if [ -n "${CACHE_DIR:-}" ] && [ -d "$CACHE_DIR/debs" ]; then
  $SUDO mkdir -p "$R/var/cache/apt/archives"
  $SUDO cp -an "$CACHE_DIR/debs/." "$R/var/cache/apt/archives/" 2>/dev/null || true
  echo "预置缓存: $(ls "$CACHE_DIR/debs" | wc -l) 个文件"
fi

# 基础配置（首次进入前）—— rootfs 属主为 root，宿主侧一律 $SUDO 写入
cat > /tmp/02-fstab <<'EOF'
LABEL=userdata  /  ext4  defaults,noatime  0  1
EOF
$SUDO install -m 644 -o 0 -g 0 /tmp/02-fstab "$R/etc/fstab"
printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost ip6-localhost ip6-loopback\n' | $SUDO tee "$R/etc/hosts" >/dev/null
echo "op6t-mobile" | $SUDO tee "$R/etc/hostname" >/dev/null
printf 'nameserver 223.5.5.5\nnameserver 119.29.29.29\nnameserver 114.114.114.114\nnameserver 8.8.8.8\n' | $SUDO tee "$R/etc/resolv.conf" >/dev/null
cat > /tmp/02-sources <<'EOF'
# 成品系统内的源：面向国内用户（中科大 → 腾讯 → 清华），与 CI 构建时的
# runner 测速选源（官方优先）是两回事
deb [arch=arm64] https://mirrors.ustc.edu.cn/debian trixie main contrib non-free non-free-firmware
deb [arch=arm64] https://mirrors.cloud.tencent.com/debian trixie main contrib non-free non-free-firmware
deb [arch=arm64] https://mirrors.tuna.tsinghua.edu.cn/debian trixie main contrib non-free non-free-firmware
EOF
$SUDO install -m 644 -o 0 -g 0 /tmp/02-sources "$R/etc/apt/sources.list"
rm -f /tmp/02-fstab /tmp/02-sources

echo "=== 内核与固件（deb 拷进 guest 再装，proot 内看不到宿主路径）==="
cp "$KERNEL_DEB" "$FIRMWARE_DEB" "$R/tmp/"
run_in /usr/bin/dpkg -i "/tmp/$(basename "$KERNEL_DEB")" "/tmp/$(basename "$FIRMWARE_DEB")"
rm -f "$R/tmp/"*.deb

echo "=== apt update ==="
run_in /usr/bin/apt-get update

echo "=== Plasma Mobile 全家桶 ==="
# 对齐 DebianOnMobile 官方元包（meta-plasma-mobile）：full→pim→core 链式带齐
# kscreen/kde-config-screenlocker/libpam-kwallet5/kscreen 等锁屏与显示管理，
# phone 补 plasma-dialer/spacebar/mmsd-tng 电话短信三件套；
# 再补 core 推荐里的 qmlkonsole/angelfish/kdeconnect 和 Discover 的 Flatpak 后端
# 官网应用清单中 trixie 有打包的其余移动应用（marble/merkuro 较重但属全家桶）
PKGS="plasma-mobile-full plasma-mobile-phone plasma-discover-backend-flatpak
qmlkonsole angelfish kdeconnect
arianna kaidan kalgebra keysmith klevernotes kongress kontrast ktrip
marble marknote merkuro neochat peruse tokodon kweather koko kwordquiz
maliit-keyboard feedbackd hfd-service iio-sensor-proxy bluedevil modemmanager
callaudiod nftables apparmor
pipewire pipewire-pulse wireplumber powerdevil upower network-manager
flatpak bubblewrap libostree-1-1
sudo locales systemd-timesyncd file openssh-server qt6-svg-plugins \
  e2fsprogs fdisk parted qtwayland5
mesa-vulkan-drivers libgl1-mesa-dri
megapixels pipewire-libcamera libcamera-tools
rmtfs qrtr-tools hexagonrpcd tqftpserv
fonts-noto-cjk"
run_in /usr/bin/apt-get install -y --no-install-recommends $PKGS

# ── 传感器链路（自动旋转/自动亮度）：SSC 支持 ──
# 6T 的加速度计/光线/距离传感器全挂在 SLPI DSP 上，经 SSC(protobuf+QMI) 读出。
# 需要 iio-sensor-proxy >= 3.9（经 libssc）；trixie 只有 3.7 无 SSC 后端。
# 从 sid 直装 3 个 deb：依赖 libqmi-glib5>=1.34 / glib>=2.80 / protobuf-c，
# trixie(1.36/2.84/1.5.1) 全满足，不污染 apt 源
echo "=== SSC 传感器支持（sid 三件套 + 加速度计 udev 规则）==="
DEB_URLS="
pool/main/libs/libssc/libssc2_0.4.4-2.1_arm64.deb
pool/main/libs/libssc/libssc-bin_0.4.4-2.1_arm64.deb
pool/main/i/iio-sensor-proxy/iio-sensor-proxy_3.9-1_arm64.deb"
$SUDO mkdir -p "$R/root/ssc-debs"
for FN in $DEB_URLS; do
  BASE=$(basename "$FN")
  curl -fsSL "https://deb.debian.org/debian/$FN" -o "/tmp/$BASE" \
    || { echo "ERROR: 下载 $BASE 失败"; exit 1; }
  $SUDO cp "/tmp/$BASE" "$R/root/ssc-debs/"
done
run_in /bin/sh -c "dpkg -i /root/ssc-debs/*.deb && rm -rf /root/ssc-debs" \
  || { echo "ERROR: libssc/iio-sensor-proxy 安装失败"; exit 1; }
# 官方 3.9 规则默认只开 ssc-light/compass；加速度计+接近是实验性，补规则启用
printf '%s\n' \
  '# 6T: 启用 SLPI/SSC 加速度计与接近传感器（自动旋转/通话息屏）' \
  'SUBSYSTEM=="misc", KERNEL=="fastrpc-adsp*", ENV{IIO_SENSOR_PROXY_TYPE}+="ssc-accel ssc-proximity"' \
  'SUBSYSTEM=="misc", KERNEL=="fastrpc-sdsp*", ENV{IIO_SENSOR_PROXY_TYPE}+="ssc-accel ssc-proximity"' \
  | $SUDO tee "$R/usr/lib/udev/rules.d/81-ssc-accel.rules" >/dev/null

# ── 关键 Recommends 补收（--no-install-recommends 的系统性误伤）──
# 全量审计 147 项被掐的 Recommends, 精选 82 项对手机桌面有实际功能的:
# wpasupplicant(WiFi 后端!) alsa-ucm-conf(UCM 框架!) rtkit(pipewire RT)
# feedbackd-device-themes(振动) plasma-desktop/wallpapers kio-extras
# 缩略图/portal/电源/modem 工具等。完整清单与理由见 scripts/recommends.txt
if [ -f "$(dirname "$0")/recommends.txt" ]; then
  RECS=$(cat "$(dirname "$0")/recommends.txt")
  run_in /usr/bin/apt-get install -y --no-install-recommends $RECS     || echo "WARN: 批量装 Recommends 失败, 逐个重试"
fi

echo "=== 保留 apt 缓存与源索引（首启更新提速，实测省 ~1.1G 不再清）==="
# 保留 /var/cache/apt/archives 与 /var/lib/apt/lists：
# 首次开机 Discover/apt 直接命中缓存与索引，更新秒装不重新拉源
# 只清理全语言翻译 469M（非缓存，不影响更新速度，与 flatpak 语言策略一致）
# locale 文件是 root 属主，必须进 chroot 以 root 执行删除
run_in /usr/bin/find /usr/share/locale -mindepth 1 -maxdepth 1 -type d \
  ! -name 'zh*' ! -name 'en*' ! -name 'C' -exec rm -rf {} +
run_in /usr/bin/du -sm /usr/share/locale || true

echo "=== Flathub 预装（Debian 未打包的官网应用，仅 zh_CN/en 翻译）==="
# mount_guest 已挂 /proc（flatpak 需读 boot_id/machine-id）
run_in /usr/bin/flatpak remote-add --if-not-exists --system flathub \
  https://dl.flathub.org/repo/flathub.flatpakrepo || true
# 全局配置：只拉 zh_CN/en 的 Locale 扩展（默认全语言翻译 ~950M/套 runtime）。
# 写进 /etc/flatpak/config 对装机后商店安装同样生效。
# 注意：trixie 的 flatpak install 不支持 --languages 选项，只靠这个配置
$SUDO mkdir -p "$R/etc/flatpak"
printf '[net]\nlanguages=zh_CN;en\n' | $SUDO tee "$R/etc/flatpak/config" >/dev/null
for app in org.kde.audiotube org.kde.plasmatube org.kde.gcompris \
           org.kde.index org.kde.kalm org.kde.francis org.kde.itinerary; do
  run_in /usr/bin/flatpak install -y --noninteractive --system flathub "$app" \
    || echo "  跳过 $app（Flathub 无 arm64 版或 ID 变动，可装机后商店手动装）"
done
# 硬校验：bwrap 失败会静默吞掉部署，这里必须数出来，少一个都不行
INSTALLED=$(run_in /usr/bin/flatpak list --app --columns=application 2>/dev/null | grep -c .)
echo "Flatpak 应用实装: $INSTALLED/7"
[ "$INSTALLED" -eq 7 ] || { echo "ERROR: Flatpak 应用数不足（bwrap 沙箱或网络问题）"; exit 1; }

echo "=== 清理多余 runtime ==="
run_in /usr/bin/flatpak uninstall -y --noninteractive --system --unused \
  || echo "  警告: runtime 清理失败（不影响功能，只是镜像肥一点）"
run_in /usr/bin/flatpak list --runtime --columns=application,branch

echo "=== 传感器注册表（SLPI/Sensor Core 所需，从设备 vendor 分区提取）==="
# hexagonrpcd 0.3.x 默认在 /usr/share/qcom/sensors/ 下找 config/ registry/ sns_reg.conf
REG_SRC="$(cd "$(dirname "$0")/.." && pwd)/firmware/sensor-registry"
$SUDO mkdir -p "$R/usr/share/qcom/sensors"
$SUDO cp -a "$REG_SRC/." "$R/usr/share/qcom/sensors/"
$SUDO chown -R 0:0 "$R/usr/share/qcom"
# 兼容按设备目录寻址的旧约定（hexagonrpcd 对 fajita DT 自动猜测失败时才走默认根）
$SUDO mkdir -p "$R/usr/share/qcom/sdm845/OnePlus/oneplus6"
$SUDO ln -sfn /usr/share/qcom/sensors "$R/usr/share/qcom/sdm845/OnePlus/oneplus6/sensors"

echo "=== OnePlus 6T 音频 UCM2（实测调好的扬声器/麦克风路由，Debian 无此配置）==="
$SUDO install -Dm644 "$(dirname "$0")/../firmware/audio/oneplus6t/HiFi.conf" \
  "$R/usr/share/alsa/ucm2/Qualcomm/sdm845/OnePlus-6T/HiFi.conf"
$SUDO install -Dm644 "$(dirname "$0")/../firmware/audio/oneplus6t/OnePlus 6T.conf" \
  "$R/usr/share/alsa/ucm2/conf.d/sdm845/OnePlus 6T.conf"

# 构建后把 archives 回写缓存目录（供 CI actions/cache 保存，下次直接命中）
if [ -n "${CACHE_DIR:-}" ]; then
  mkdir -p "$CACHE_DIR/debs"
  cp -an "$R/var/cache/apt/archives/." "$CACHE_DIR/debs/" 2>/dev/null || true
  echo "回写缓存: $(ls "$CACHE_DIR/debs"/*.deb 2>/dev/null | wc -l) 个 deb"
fi

umount_guest

echo "完成：$(grep -c 'install ok installed' "$R/var/lib/dpkg/status") 个包已安装"
