#!/usr/bin/env bash
# KDEOS for OnePlus 6T — boot.img 产出校验
# 解包并核对 header 字段、kernel/ramdisk 魔数、DTB 魔数，防止坏镜像被上传发布
# 用法: bash boot/verify-boot.sh <boot.img>
set -euo pipefail

IMG="${1:?usage: verify-boot.sh <boot.img>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "[verify] FAIL: $*"; exit 1; }

# ── 1. 大小与对齐 ─────────────────────────────────────────────
[ -s "$IMG" ] || fail "镜像不存在或为空"
[ $(( $(stat -c%s "$IMG") % 4096 )) -eq 0 ] || fail "镜像大小不是 4096 对齐"
ok() { echo "[verify] OK: $*"; }
ok "大小 $(stat -c%s "$IMG") 字节，4096 对齐"

# ── 2. 解包核对 header（boot header v1 布局）─────────────────
python3 - "$IMG" <<'PY'
import struct, sys
raw = open(sys.argv[1], 'rb').read()
assert raw[:8] == b'ANDROID!', 'boot header magic 不是 ANDROID!'
(kernel_size, kernel_addr, ramdisk_size, ramdisk_addr, _second_size,
 _second_addr, tags_addr, page_size, header_version, _os_version) = struct.unpack('<10I', raw[8:48])
assert page_size == 4096, f'page_size={page_size} 应为 4096'
assert header_version == 1, f'header_version={header_version} 应为 1'
assert kernel_addr == 0x80008000, f'kernel_addr={kernel_addr:#x}'
assert ramdisk_addr == 0x81000000, f'ramdisk_addr={ramdisk_addr:#x}'
assert tags_addr == 0x80000100, f'tags_addr={tags_addr:#x}'
cmdline = raw[64:64+512].split(b'\x00')[0].decode()
for tok in ('rdinit=/init', 'console=tty0', 'rootwait', 'clk_ignore_unused', 'fbcon=font:TER16x32'):
    assert tok in cmdline, f'cmdline 缺少 {tok}: {cmdline!r}'
assert 0 < kernel_size < 64*1024*1024 and 0 < ramdisk_size < 64*1024*1024, 'kernel/ramdisk 尺寸异常'
print(f'[verify] OK: header v1 / page 4096 / kernel {kernel_size} B / ramdisk {ramdisk_size} B')
print(f'[verify] OK: cmdline = {cmdline}')
PY

# ── 3. 解包 kernel/ramdisk 段并核对魔数 ───────────────────────
python3 "$(dirname "$0")/tools/unpack_bootimg.py" --boot_img "$IMG" --out "$WORK" > /dev/null \
  || fail "unpack_bootimg 解包失败"

python3 - "$WORK/kernel" <<'PY'
import zlib, sys
raw = open(sys.argv[1], 'rb').read()
assert raw[:2] == b'\x1f\x8b', 'kernel 段开头不是 gzip 流'
# DTB 魔数在 DTB 开头（紧跟 gzip 流结束处），不在 kernel 段末尾（那是 DTB 字符串表）
dec = zlib.decompressobj(31)
img = dec.decompress(raw)
rest = dec.unused_data
assert len(img) > 16*1024*1024, f'解压后 Image 只有 {len(img)} B，异常'
assert rest[:4] == b'\xd0\x0d\xfe\xed', f'gzip 流之后的追加段不是 DTB（{rest[:4].hex()}）'
assert b'oneplus,fajita' in rest, 'DTB 里没有 fajita compatible'
print(f'[verify] OK: kernel = gzip Image({len(img)} B) + fajita.dtb({len(rest)} B)')
PY

python3 - "$WORK/ramdisk" <<'PY'
import gzip, sys
raw = open(sys.argv[1], 'rb').read()
assert raw[:2] == b'\x1f\x8b', 'ramdisk 不是 gzip'
cpio = gzip.decompress(raw)
assert b'TRAILER!!!' in cpio, 'ramdisk 解压后没有 cpio newc 结尾标记'
print(f'[verify] OK: ramdisk = gzip cpio ({len(raw)} B → 解压 {len(cpio)} B)')
PY

echo "[verify] 全部通过: $IMG"
