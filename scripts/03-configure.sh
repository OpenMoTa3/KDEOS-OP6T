#!/bin/bash
# KDEOS for OnePlus 6T — 步骤 3：账号/中文/自启/扩容服务/输入法配置
# 用法: sudo bash scripts/03-configure.sh [rootfs目录]
set -euo pipefail
R="${1:-mobile-rootfs}"
DESKTOP_USER="${DESKTOP_USER:-user}"
DESKTOP_PASS="${DESKTOP_PASS:-6}"   # 桌面密码，默认 6
SUDO=""
[ "$(id -u)" != 0 ] && SUDO="sudo"
# CI 非 root：02 脚本 chroot 装包时 dpkg 以 root 创建了部分目录，宿主侧
# 直接 ln/cat 会 Permission denied——先把属主临时还给 runner，结尾统一归还 root
[ "$(id -u)" != 0 ] && $SUDO chown -R "$(id -u):$(id -g)" "$R"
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
HASH=$(openssl passwd -6 "$DESKTOP_PASS")
python3 - "$R/etc/shadow" "$HASH" <<PY
import sys
p, h = sys.argv[1], sys.argv[2]
out = []
for ln in open(p).read().splitlines():
    if ln.startswith('root:') or ln.startswith('${DESKTOP_USER}:'):
        parts = ln.split(':'); parts[1] = h; ln = ':'.join(parts)
    out.append(ln)
open(p, 'w').write('\n'.join(out) + '\n')
PY
chmod 640 "$R/etc/shadow"
echo "$DESKTOP_USER ALL=(ALL:ALL) NOPASSWD: ALL" > "$R/etc/sudoers.d/00-user"
chmod 440 "$R/etc/sudoers.d/00-user"
# minbase rootfs 可能缺某些组（如 seat 由完整 udev/systemd 创建），先补齐再 usermod
for g in video render input audio seat sudo users dialout kvm plugdev bluetooth netdev systemd-journal; do
  pr /usr/sbin/groupadd -f "$g"
done
pr /usr/sbin/usermod -aG video,render,input,audio,seat,sudo,users,dialout,kvm,plugdev,bluetooth,netdev,systemd-journal "$DESKTOP_USER"

echo "=== 2. locale / 时区 / machine-id ==="
sed -i 's/^# *zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/; s/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$R/etc/locale.gen"
pr /usr/bin/localedef -i zh_CN -f UTF-8 zh_CN.UTF-8 || true
pr /usr/bin/localedef -i en_US -f UTF-8 en_US.UTF-8 || true
printf 'LANG=zh_CN.UTF-8\n' > "$R/etc/default/locale"
ln -sfn /usr/share/zoneinfo/Asia/Shanghai "$R/etc/localtime"
printf 'Asia/Shanghai\n' > "$R/etc/timezone"
[ -s "$R/etc/machine-id" ] || printf '%s\n' "$(cat /proc/sys/kernel/random/uuid | tr -d '-')" > "$R/etc/machine-id"
chmod 444 "$R/etc/machine-id"
mkdir -p "$R/var/lib/dbus" && cp -f "$R/etc/machine-id" "$R/var/lib/dbus/machine-id"

echo "=== 3. Plasma Mobile 自启（graphical.target 默认）==="
mkdir -p "$R/etc/systemd/system/graphical.target.wants" \
         "$R/etc/systemd/system/plasma-mobile.service.d"
ln -sfn /usr/lib/systemd/system/plasma-mobile.service \
        "$R/etc/systemd/system/graphical.target.wants/plasma-mobile.service"
# 自启会话专用 PAM：systemd 无法提供密码，PAMName=login 会因已设密码认证失败
# 导致 startplasmamobile 反复重启（表现即“一直登录/黑屏循环”）。
# 该 PAM 仅作用于 plasma-mobile.service，tty1 getty 与 ssh 仍需正常密码。
cat > "$R/etc/pam.d/plasma-mobile" <<'EOF'
auth     required pam_permit.so
account  required pam_permit.so
session  required pam_unix.so
session  optional pam_loginuid.so
session  optional pam_systemd.so
EOF
cat > "$R/etc/systemd/system/plasma-mobile.service.d/10-op6t.conf" <<EOF
[Unit]
After=op6t-resize-rootfs.service
Wants=op6t-resize-rootfs.service
[Service]
Environment=LANG=zh_CN.UTF-8
Environment=HOME=/home/${DESKTOP_USER}
PAMName=plasma-mobile
EOF
# SSH 远程调试（openssh-server 由 02 安装）
mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
ln -sfn /usr/lib/systemd/system/ssh.service \
        "$R/etc/systemd/system/multi-user.target.wants/ssh.service"
ln -sfn /usr/lib/systemd/system/graphical.target "$R/etc/systemd/system/default.target"

echo "=== 4. 首次开机自动扩容 ==="
cat > "$R/usr/local/sbin/op6t-resize-rootfs" <<'EOF'
#!/bin/sh
DEV=$(findmnt -n -o SOURCE /)
case "$DEV" in
  /dev/*[0-9]) PART="$DEV"; DEV="${DEV%[0-9]}" ;;
esac
if [ -n "${PART:-}" ]; then
  SIZE=$(cat "/sys/class/block/${PART##*/}/size" 2>/dev/null || echo 0)
  DISK=$(cat "/sys/class/block/${DEV##*/}/size" 2>/dev/null || echo 0)
  [ "$SIZE" -lt "$DISK" ] && {
    echo ",+" | sfdisk -N "${PART##*/}" --no-rand-sign "$DEV" >/dev/null 2>&1 || true
    partprobe "$DEV" 2>/dev/null || true
  }
fi
resize2fs "$PART" >/dev/null 2>&1 || true
systemctl disable op6t-resize-rootfs.service 2>/dev/null || true
exit 0
EOF
chmod 755 "$R/usr/local/sbin/op6t-resize-rootfs"
cat > "$R/etc/systemd/system/op6t-resize-rootfs.service" <<'EOF'
[Unit]
Description=Resize rootfs to fill userdata partition (first boot)
DefaultDependencies=no
After=systemd-remount-fs.service
Before=graphical.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/op6t-resize-rootfs
TimeoutSec=180
EOF
ln -sfn /etc/systemd/system/op6t-resize-rootfs.service \
        "$R/etc/systemd/system/graphical.target.wants/op6t-resize-rootfs.service"

echo "=== 5. 服务启用（校时/网络/modem/蓝牙）==="
ln -sfn /usr/lib/systemd/system/systemd-timesyncd.service "$R/etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service"
cat > "$R/etc/systemd/timesyncd.conf" <<'EOF'
[Time]
NTP=ntp.aliyun.com time1.cloud.tencent.com pool.ntp.org
FallbackNTP=0.debian.pool.ntp.org 1.debian.pool.ntp.org 2.debian.pool.ntp.org
EOF
cat > "$R/etc/systemd/resolved.conf" <<'EOF'
[Resolve]
DNS=223.5.5.5 119.29.29.29 114.114.114.114 8.8.8.8
FallbackDNS=1.1.1.1 8.8.4.4
EOF
# 注意单元名大小写：Debian 是 NetworkManager.service / ModemManager.service；
# hexagonrpcd(-resume/-suspend) 由包 postinst 启用进 default.target.wants，此处不动
for svc in NetworkManager ModemManager bluetooth; do
  ln -sfn "/usr/lib/systemd/system/$svc.service" \
    "$R/etc/systemd/system/multi-user.target.wants/$svc.service" 2>/dev/null || true
done
for svc in rmtfs.service qrtr-ns.service tqftpserv.service; do
  [ -f "$R/usr/lib/systemd/system/$svc" ] && \
    ln -sfn "/usr/lib/systemd/system/$svc" "$R/etc/systemd/system/multi-user.target.wants/$svc"
done

echo "=== 6. Flathub ==="
mkdir -p "$R/var/lib/flatpak/repo"
# flatpak 需要 /proc/sys/kernel/random/boot_id，chroot 里需临时挂 /proc//sys，
# 用完即卸（必须在结尾 chown -R 之前，避免递归进虚拟文件系统）
if [ "$(uname -m)" = "aarch64" ] && [ "$(id -u)" != 0 ]; then
  $SUDO mount -t proc proc "$R/proc" 2>/dev/null || true
  $SUDO mount --rbind /sys "$R/sys" 2>/dev/null || true
elif [ "$(uname -m)" = "aarch64" ]; then
  mount -t proc proc "$R/proc" 2>/dev/null || true
  mount --rbind /sys "$R/sys" 2>/dev/null || true
fi
pr /usr/bin/flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
# 递归卸载 $base 下所有挂载（含 rbind 带进来的子挂载），带校验重试；
# 卸载失败会污染后续 chown，这里必须失败即报错，不允许静默吞错
umount_tree() {
  local base="$1" i remaining mp
  for i in 1 2 3 4 5; do
    remaining=$(grep -F "$base" /proc/self/mounts | wc -l)
    [ "$remaining" -eq 0 ] && return 0
    echo "  卸载 $base 下 $remaining 个挂载（第 $i 轮）"
    grep -F "$base" /proc/self/mounts | awk '{print $2}' | sort -r | \
      while read -r mp; do
        sudo umount "$mp" 2>/dev/null || sudo umount -l "$mp" 2>/dev/null || true
      done
  done
  return 1
}

if [ "$(uname -m)" = "aarch64" ]; then
  umount_tree "$R/sys" || { echo "ERROR: $R/sys 仍有挂载未卸载" >&2; exit 1; }
  umount_tree "$R/proc" || { echo "ERROR: $R/proc 仍有挂载未卸载" >&2; exit 1; }
fi

echo "=== 7. 收尾 ==="
printf '127.0.1.1\top6t-mobile\n' >> "$R/etc/hosts"
rm -rf "$R/usr/bin/qemu-aarch64-static" "$R/debootstrap"

# CI 非 root 构建时，恢复镜像内文件属主为 root（打包前必须）
if [ "$(id -u)" != 0 ]; then
  sudo chown -R 0:0 "$R"
fi
# chown -R 0:0 会把桌面用户 home 一并抹成 root —— 必须归还 uid 1000，
# 否则会话 WorkingDirectory/HOME 失败，直接进登录循环
UID_1000=$(awk -F: -v u="$DESKTOP_USER" '$1==u{print $3}' "$R/etc/passwd")
if [ -n "$UID_1000" ] && [ "$UID_1000" != "0" ]; then
  $SUDO chown -R "$UID_1000":"$UID_1000" "$R/home/$DESKTOP_USER"
  $SUDO chmod 700 "$R/home/$DESKTOP_USER"
fi

echo "DONE"
