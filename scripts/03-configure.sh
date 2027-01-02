#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 3：账号/中文/自启/扩容服务/输入法配置
# 用法: sudo bash scripts/03-configure.sh [rootfs目录]
# 注意：本脚本不做任何 chown！所有对 rootfs 的写操作一律在 chroot 内以 root
# 执行（pr /bin/sh）。历史版本用「chown 给 runner → 改完 chown 回 root」的
# 方案，实测 chown 会把整棵树的 suid/sgid 位剥掉（sudo/su/mount 全废）、
# 还会抹掉 /home/user 属主，导致登录循环，已彻底废弃。
set -euo pipefail
R="${1:-mobile-rootfs}"
DESKTOP_USER="${DESKTOP_USER:-user}"
DESKTOP_PASS="${DESKTOP_PASS:-6}"   # 桌面密码，默认 6
SUDO=""
[ "$(id -u)" != 0 ] && SUDO="sudo"
pr() {
  if [ "$(uname -m)" = "aarch64" ]; then
    DEBIAN_FRONTEND=noninteractive $SUDO chroot "$R" "$@"   # ARM 原生直接 chroot
  else
    DEBIAN_FRONTEND=noninteractive proot -0 -q qemu-aarch64-static -r "$R" "$@"
  fi
}

echo "=== 1. 桌面用户 (uid 1000) ==="
if ! grep -q "^$DESKTOP_USER:" "$R/etc/passwd"; then
  pr /usr/sbin/useradd -m -u 1000 -s /bin/bash -c "user" "$DESKTOP_USER"
fi
# 密码在 chroot 内设置（usermod -p），不动宿主侧的 /etc/shadow
HASH=$(openssl passwd -6 "$DESKTOP_PASS")
pr /usr/sbin/usermod -p "$HASH" root
pr /usr/sbin/usermod -p "$HASH" "$DESKTOP_USER"
pr /bin/sh -c "printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' '$DESKTOP_USER' > /etc/sudoers.d/00-user && chmod 440 /etc/sudoers.d/00-user"
# minbase rootfs 可能缺某些组（如 seat 由完整 udev/systemd 创建），先补齐再 usermod
for g in video render input audio seat sudo users dialout kvm plugdev bluetooth netdev systemd-journal; do
  pr /usr/sbin/groupadd -f "$g"
done
pr /usr/sbin/usermod -aG video,render,input,audio,seat,sudo,users,dialout,kvm,plugdev,bluetooth,netdev,systemd-journal "$DESKTOP_USER"
pr /bin/chmod 700 "/home/$DESKTOP_USER"

echo "=== 2. locale / 时区 / machine-id ==="
pr /bin/sed -i 's/^# *zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/; s/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
pr /usr/bin/localedef -i zh_CN -f UTF-8 zh_CN.UTF-8 || true
pr /usr/bin/localedef -i en_US -f UTF-8 en_US.UTF-8 || true
pr /bin/sh -c "printf 'LANG=zh_CN.UTF-8\n' > /etc/default/locale; \
  ln -sfn /usr/share/zoneinfo/Asia/Shanghai /etc/localtime; \
  printf 'Asia/Shanghai\n' > /etc/timezone; \
  [ -s /etc/machine-id ] || printf '%s\n' $(cat /proc/sys/kernel/random/uuid | tr -d '-') > /etc/machine-id; \
  chmod 444 /etc/machine-id; \
  mkdir -p /var/lib/dbus && cp -f /etc/machine-id /var/lib/dbus/machine-id"

echo "=== 3. Plasma Mobile 自启（graphical.target 默认）==="
# 自启会话专用 PAM：systemd 无法提供密码，PAMName=login 会因已设密码认证失败
# 导致 startplasmamobile 反复重启（表现即“一直登录/黑屏循环”）。
# 该 PAM 仅作用于 plasma-mobile.service，tty1 getty 与 ssh 仍需正常密码。
pr /bin/sh <<EOF
set -e
mkdir -p /etc/systemd/system/graphical.target.wants \
         /etc/systemd/system/plasma-mobile.service.d \
         /etc/systemd/system/multi-user.target.wants
ln -sfn /usr/lib/systemd/system/plasma-mobile.service \
        /etc/systemd/system/graphical.target.wants/plasma-mobile.service
cat > /etc/pam.d/plasma-mobile <<'PAM'
auth     required pam_permit.so
account  required pam_permit.so
session  required pam_unix.so
session  optional pam_loginuid.so
session  optional pam_systemd.so
PAM
cat > /etc/systemd/system/plasma-mobile.service.d/10-op6t.conf <<'DROP'
[Unit]
After=op6t-resize-rootfs.service
Wants=op6t-resize-rootfs.service
[Service]
Environment=LANG=zh_CN.UTF-8
Environment=HOME=/home/${DESKTOP_USER}
PAMName=plasma-mobile
DROP
# SSH 远程调试（openssh-server 由 02 安装）
ln -sfn /usr/lib/systemd/system/ssh.service \
        /etc/systemd/system/multi-user.target.wants/ssh.service
# Debian wiki (InstallingDebianOn/OnePlus/OnePlus6): alsa-restore 会在
# 开机时写烂 sdm845 声卡状态, 必须屏蔽, 音频交给 wireplumber/UCM 管
ln -sfn /dev/null /etc/systemd/system/alsa-restore.service
# WirePlumber 0.5 在 sdm845 上的已知问题(pmOS !2719 / Mobian 实测):
# pipewire 默认 S24LE 在 sdm845 内核驱动上有问题 → 强制 HiFi 节点用
# S16LE + 大 period; 通话节点禁用自动挂起(否则打进打出无声)
mkdir -p /etc/wireplumber/wireplumber.conf.d
cat > /etc/wireplumber/wireplumber.conf.d/51-qcom-sdm845.conf <<'WP'
monitor.alsa.rules = [
  {
    matches = [
      { node.name = "~alsa_output.*.HiFi*__sink" }
      { node.name = "~alsa_input.*.HiFi*__source" }
    ]
    actions = {
      update-props = {
        audio.format = "S16LE"
        audio.rate = 48000
        api.alsa.period-size = 4096
        api.alsa.period-num = 6
        api.alsa.headroom = 512
      }
    }
  },
  {
    matches = [
      { node.name = "~alsa_output.*.Voice_Call*__sink" }
      { node.name = "~alsa_input.*.Voice_Call*__source" }
    ]
    actions = {
      update-props = {
        audio.format = "S16LE"
        session.suspend-timeout-seconds = 0
      }
    }
  }
]
WP
# 内核态 PD mapper：高通 DSP/modem 保护域映射（Debian 无用户态 pd-mapper 包）
# qcom_pd_mapper 无 udev 别名不会自动加载，必须在 remoteproc 加载 DSP 固件前就绪
mkdir -p /etc/modules-load.d
cat > /etc/modules-load.d/qcom-modem.conf <<'MOD'
qrtr
qcom_pd_mapper
MOD
# 手电筒: DT 节点 compatible 首位是 qcom,pmi8998-flash-led, 而驱动
# leds_qcom_flash 的 udev 别名只挂在第二位的 qcom,spmi-flash-led 上;
# udev 的 MODALIAS 只携带第一个 compatible → 模块永远不自动加载
# → /sys/class/leds/white:flash 不存在 → 快捷设置手电筒磁贴永久灰。
# 必须显式加载。写 brightness 权限由 plasma-mobile-tweaks 的 udev 规则
# (60-plasma-mobile-tweaks.rules, *:flash/*:torch chmod 666) 兜底。
cat > /etc/modules-load.d/qcom-flash-led.conf <<'MOD'
led_class_flash
leds_qcom_flash
MOD
ln -sfn /usr/lib/systemd/system/graphical.target /etc/systemd/system/default.target
# 虚拟键盘：KWin Wayland 必须显式指定 InputMethod，否则 maliit 永不启动
cat > /etc/xdg/kwinrc <<'KWINRC'
[Wayland]
InputMethod=/usr/share/applications/com.github.maliit.keyboard.desktop
KWINRC
EOF

echo "=== 4. 首次开机自动扩容 + swap ==="
pr /bin/sh <<'EOF'
set -e
cat > /usr/local/sbin/op6t-resize-rootfs <<'RESIZE'
#!/bin/sh
# 首启扩容 rootfs 到整个 userdata 分区（依赖 e2fsprogs/fdisk，02 已装）
PART=$(findmnt -n -o SOURCE /)
case "$PART" in
  /dev/*[0-9]) ;;
  *) echo "root 非分区设备: $PART，跳过"; exit 0 ;;
esac
# 正确取父盘（老脚本 ${DEV%[0-9]} 对两位分区号 sda31 会错切成 sda3）
DISKDEV=$(lsblk -sno PKNAME "$PART" 2>/dev/null | tail -1)
[ -n "$DISKDEV" ] || { echo "无法确定父盘，跳过"; exit 0; }
DISK="/dev/$DISKDEV"
SIZE=$(cat "/sys/class/block/${PART##*/}/size" 2>/dev/null || echo 0)
DISKSIZE=$(cat "/sys/class/block/$DISKDEV/size" 2>/dev/null || echo 0)
echo "rootfs=$PART(${SIZE}扇区) 磁盘=$DISK(${DISKSIZE}扇区)"
if [ "$DISKSIZE" -gt 0 ] && [ "$SIZE" -lt "$DISKSIZE" ]; then
  echo ",+" | sfdisk -N "${PART##*/}" --no-rand-sign "$DISK" || true
  partprobe "$DISK" 2>/dev/null || blockdev --rereadpt "$DISK" || true
  sleep 1
else
  echo "分区已占满整盘，无需扩容"
fi
if command -v resize2fs >/dev/null 2>&1; then
  resize2fs "$PART" || echo "WARN: resize2fs 失败"
else
  echo "ERROR: resize2fs 不存在（e2fsprogs 未装？）"
fi
systemctl disable op6t-resize-rootfs.service 2>/dev/null || true
exit 0
RESIZE
chmod 755 /usr/local/sbin/op6t-resize-rootfs
cat > /etc/systemd/system/op6t-resize-rootfs.service <<'UNIT'
[Unit]
Description=Resize rootfs to fill userdata partition (first boot)
DefaultDependencies=no
After=systemd-remount-fs.service
Before=graphical.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/op6t-resize-rootfs
TimeoutSec=180
StandardOutput=journal
StandardError=journal
UNIT
ln -sfn /etc/systemd/system/op6t-resize-rootfs.service \
        /etc/systemd/system/graphical.target.wants/op6t-resize-rootfs.service

# 内核未编 zram(CONFIG_ZRAM not set)，改用 userdata 上的 swapfile 兜底 OOM
# （CONFIG_SWAP=y）。幂等：swap 在则只补 fstab。
cat > /usr/local/sbin/op6t-swap-setup <<'SWAP'
#!/bin/sh
SWAPFILE=/swapfile
if ! swapon --show=NAME --noheadings 2>/dev/null | grep -q .; then
  if [ ! -f "$SWAPFILE" ]; then
    echo "创建 3G swapfile..."
    dd if=/dev/zero of="$SWAPFILE" bs=1M count=3072 status=none && \
      chmod 600 "$SWAPFILE" && mkswap "$SWAPFILE" >/dev/null
  fi
  swapon "$SWAPFILE" || { echo "WARN: swapon 失败"; rm -f "$SWAPFILE"; exit 0; }
fi
grep -q "^$SWAPFILE " /etc/fstab 2>/dev/null || \
  printf '%s none swap sw 0 0\n' "$SWAPFILE" >> /etc/fstab
echo "swap 就绪: $(swapon --show)"
exit 0
SWAP
chmod 755 /usr/local/sbin/op6t-swap-setup
cat > /etc/systemd/system/op6t-swap-setup.service <<'UNIT'
[Unit]
Description=Create swapfile on userdata (OOM protection, no zram in kernel)
DefaultDependencies=no
After=systemd-remount-fs.service op6t-resize-rootfs.service
Wants=op6t-resize-rootfs.service
Before=graphical.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/op6t-swap-setup
TimeoutSec=300
StandardOutput=journal
StandardError=journal
UNIT
ln -sfn /etc/systemd/system/op6t-swap-setup.service \
        /etc/systemd/system/graphical.target.wants/op6t-swap-setup.service
EOF

echo "=== 5. 服务启用（校时/网络/modem/蓝牙）==="
pr /bin/sh <<'EOF'
set -e
ln -sfn /usr/lib/systemd/system/systemd-timesyncd.service \
        /etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service
cat > /etc/systemd/timesyncd.conf <<'NTP'
[Time]
NTP=ntp.aliyun.com time1.cloud.tencent.com pool.ntp.org
FallbackNTP=0.debian.pool.ntp.org 1.debian.pool.ntp.org 2.debian.pool.ntp.org
NTP
cat > /etc/systemd/resolved.conf <<'DNS'
[Resolve]
DNS=223.5.5.5 119.29.29.29 114.114.114.114 8.8.8.8
FallbackDNS=1.1.1.1 8.8.4.4
DNS
EOF
# 注意单元名大小写：Debian 是 NetworkManager.service / ModemManager.service；
# hexagonrpcd(-resume/-suspend) 由包 postinst 启用进 default.target.wants，此处不动
for svc in NetworkManager ModemManager bluetooth; do
  pr /bin/ln -sfn "/usr/lib/systemd/system/$svc.service" \
    "/etc/systemd/system/multi-user.target.wants/$svc.service" 2>/dev/null || true
done
for svc in rmtfs.service qrtr-ns.service tqftpserv.service; do
  [ -f "$R/usr/lib/systemd/system/$svc" ] && \
    pr /bin/ln -sfn "/usr/lib/systemd/system/$svc" "/etc/systemd/system/multi-user.target.wants/$svc"
done

echo "=== 6. Flathub ==="
if [ "$(uname -m)" = "aarch64" ]; then
  $SUDO mount -t proc proc "$R/proc" 2>/dev/null || true
  $SUDO mount --rbind /sys "$R/sys" 2>/dev/null || true
fi
pr /usr/bin/flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
# 递归卸载 $base 下所有挂载（含 rbind 带进来的子挂载），带校验重试；
# 卸载失败会污染后续 umount 与打包，这里必须失败即报错，不允许静默吞错
umount_tree() {
  local base="$1" i remaining mp
  for i in 1 2 3 4 5; do
    remaining=$(grep -F "$base" /proc/self/mounts | wc -l)
    [ "$remaining" -eq 0 ] && return 0
    echo "  卸载 $base 下 $remaining 个挂载（第 $i 轮）"
    grep -F "$base" /proc/self/mounts | awk '{print $2}' | sort -r | \
      while read -r mp; do
        $SUDO umount "$mp" 2>/dev/null || $SUDO umount -l "$mp" 2>/dev/null || true
      done
  done
  return 1
}

if [ "$(uname -m)" = "aarch64" ]; then
  umount_tree "$R/sys" || { echo "ERROR: $R/sys 仍有挂载未卸载" >&2; exit 1; }
  umount_tree "$R/proc" || { echo "ERROR: $R/proc 仍有挂载未卸载" >&2; exit 1; }
fi

echo "=== 7. 收尾 ==="
pr /bin/sh -c "printf '127.0.1.1\top6t-mobile\n' >> /etc/hosts; rm -rf /usr/bin/qemu-aarch64-static /debootstrap"

echo "DONE"
