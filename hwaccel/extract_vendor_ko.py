#!/usr/bin/env python3
"""从原厂固件备份 mtd13-rootfsa.bin 自动提取 hwaccel 所需的 12 个 .ko 到 hwaccel/vendor-ko/。

不随仓库分发 .ko（版权归设备厂商）。本脚本只从用户自己的原厂固件备份中提取，
输出目录 hwaccel/vendor-ko/ 已加入 .gitignore，deploy.py 会自动读取并推送到设备。

用法：
    python hwaccel/extract_vendor_ko.py
    python hwaccel/extract_vendor_ko.py --from /path/to/mtd13-rootfsa.bin

不传 --from 时默认查找仓库同级的：
    ../rax3000h-flasher/backup/mtd13-rootfsa.bin

流程：解析 UBI 卷得到 SquashFS -> 调用 unsquashfs 只提取这 12 个 .ko -> 写入 vendor-ko/。
Linux 需要安装 squashfs-tools；Windows 自动调用 WSL 里的 unsquashfs。
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
PARENT = os.path.dirname(REPO)
VENDOR_KO_DIR = os.path.join(HERE, "vendor-ko")
DEFAULT_BACKUP = os.path.join(PARENT, "rax3000h-flasher", "backup", "mtd13-rootfsa.bin")

# 与 vendor-extra.sh 保持一致的 12 个模块
REQUIRED_KO = [
    "hi_efuse.ko",
    "hi_kpmupwm.ko",
    "pwm-regulator.ko",
    "hi_clk_corrector.ko",
    "hi_cpufreq.ko",
    "hi_kcfe_lrn_l3.ko",
    "hi_kcfe_lrn_mc.ko",
    "hi_kcfe_mc_list.ko",
    "hi_kcfe_lrn_vxlan.ko",
    "hi_khslink.ko",
    "hi_knet_cdev.ko",
    "hi_tvsensor.ko",
]


def log(msg):
    print(msg, flush=True)


def missing_names(out_dir):
    return [n for n in REQUIRED_KO if not os.path.isfile(os.path.join(out_dir, n))]


def write_ko(out_dir, name, data):
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, name), "wb") as f:
        f.write(data)
    log(f"  + {name} ({len(data)} B)")


# ---------- SquashFS（native unsquashfs 或 Windows WSL 里的 unsquashfs） ----------

def _wsl_path(path):
    p = os.path.abspath(path).replace("\\", "/")
    r = subprocess.run(["wsl.exe", "wslpath", "-a", p],
                       capture_output=True, text=True, errors="replace")
    if r.returncode != 0 or not r.stdout.strip():
        raise RuntimeError(f"wslpath 转换失败: {path}: {r.stderr.strip()}")
    return r.stdout.strip()


def _squashfs_mode():
    if shutil.which("unsquashfs"):
        return "native"
    if os.name == "nt" and shutil.which("wsl"):
        r = subprocess.run(["wsl.exe", "sh", "-c", "command -v unsquashfs"],
                           capture_output=True, text=True, errors="replace")
        if r.returncode == 0 and r.stdout.strip():
            return "wsl"
    raise RuntimeError(
        "需要 unsquashfs：Linux 请安装 squashfs-tools；Windows 请在 WSL 里安装 squashfs-tools"
    )


def _unsquashfs_list(image_path):
    mode = _squashfs_mode()
    if mode == "native":
        cmd = ["unsquashfs", "-ll", image_path]
    else:
        cmd = ["wsl.exe", "unsquashfs", "-ll", _wsl_path(image_path)]
    r = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if r.returncode != 0:
        raise RuntimeError(f"unsquashfs -ll 失败: {r.stderr.strip()[:300]}")
    return r.stdout


def _unsquashfs_extract(image_path, rel_paths, dest_dir):
    mode = _squashfs_mode()
    if mode == "native":
        cmd = ["unsquashfs", "-no-progress", "-no-exit-code", "-d", dest_dir, image_path] + rel_paths
    else:
        cmd = ["wsl.exe", "unsquashfs", "-no-progress", "-no-exit-code",
               "-d", _wsl_path(dest_dir), _wsl_path(image_path)] + rel_paths
    r = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if r.returncode != 0 and not os.path.isdir(dest_dir):
        raise RuntimeError(f"unsquashfs 失败: {r.stderr.strip()[:300]}")


def extract_from_squashfs(image_path, out_dir, missing):
    """只提取 12 个 .ko（不整包解出 rootfs，也不碰设备节点）。"""
    listing = _unsquashfs_list(image_path)
    marker = "squashfs-root/"
    want = set(missing)
    found = {}
    for line in listing.splitlines():
        idx = line.find(marker)
        if idx < 0:
            continue
        rel = line[idx + len(marker):].strip()
        if not rel:
            continue
        base = os.path.basename(rel)
        if base in want and base not in found:
            found[base] = rel
    if not found:
        return 0
    tmp_parent = tempfile.mkdtemp(prefix="hwaccel-ko-")
    dest = os.path.join(tmp_parent, "root")
    try:
        _unsquashfs_extract(image_path, list(found.values()), dest)
        n = 0
        for name, rel in found.items():
            src = os.path.join(dest, rel.replace("/", os.sep))
            if not os.path.isfile(src):
                continue
            with open(src, "rb") as f:
                write_ko(out_dir, name, f.read())
            n += 1
        return n
    finally:
        shutil.rmtree(tmp_parent, ignore_errors=True)


# ---------- 原厂分区 UBI 备份（UBI 卷内是 SquashFS） ----------

def extract_ubi_squashfs(raw):
    """按 UBI EC/VID 头从原厂 rootfs 分区备份重组出 SquashFS 字节。"""
    PEB = 131072
    vols = {}
    for base_off in range(0, len(raw) - PEB + 1, PEB):
        blk = raw[base_off:base_off + PEB]
        if blk[:4] != b"UBI#" or len(blk) < 64 or blk[4] != 1:
            continue
        vid_off, data_off = struct.unpack_from(">II", blk, 16)
        if vid_off < 64 or vid_off + 64 > PEB or data_off < 64 or data_off > PEB:
            continue
        vid = blk[vid_off:vid_off + 64]
        if vid[:4] != b"UBI!":
            continue
        if (zlib.crc32(vid[:60]) ^ 0xFFFFFFFF) != struct.unpack_from(">I", vid, 60)[0]:
            continue
        vol_type = vid[5]
        vol_id = struct.unpack_from(">I", vid, 8)[0]
        lnum = struct.unpack_from(">I", vid, 12)[0]
        if lnum == 0xFFFFFFFF or vol_id >= 128:
            continue
        if vol_type == 2:
            data_len = struct.unpack_from(">I", vid, 20)[0]
            if data_len > PEB - data_off:
                continue
            data = blk[data_off:data_off + data_len]
            if (zlib.crc32(data) ^ 0xFFFFFFFF) != struct.unpack_from(">I", vid, 32)[0]:
                continue
        else:
            data = blk[data_off:]
        sqnum = struct.unpack_from(">Q", vid, 40)[0]
        vol = vols.setdefault(vol_id, {})
        prev = vol.get(lnum)
        if prev is None or sqnum > prev[0]:
            vol[lnum] = (sqnum, data)
    for vol_id in sorted(vols):
        vol = vols[vol_id]
        if sorted(vol) != list(range(len(vol))):
            continue
        data = b"".join(vol[i][1] for i in sorted(vol))
        if data[:4] != b"hsqs":
            continue
        size = struct.unpack_from("<Q", data, 40)[0]
        if size <= len(data):
            return data[:size]
    return None


def ensure_vendor_ko(out_dir=VENDOR_KO_DIR, backup_path=None):
    """从原厂备份提取缺失的 .ko 到 out_dir；返回最终找到的 {name: path}。"""
    os.makedirs(out_dir, exist_ok=True)
    missing = missing_names(out_dir)
    if not missing:
        return {n: os.path.join(out_dir, n) for n in REQUIRED_KO}

    src = backup_path or DEFAULT_BACKUP
    if not os.path.isfile(src):
        log(f"未找到原厂固件备份: {src}")
        log("请将 mtd13-rootfsa.bin 放到仓库同级的 rax3000h-flasher/backup/，或用 --from 指定。")
        return {n: os.path.join(out_dir, n) for n in REQUIRED_KO
                if os.path.isfile(os.path.join(out_dir, n))}

    with open(src, "rb") as f:
        raw = f.read()
    if raw[:4] == b"hsqs":
        sq = raw
    else:
        sq = extract_ubi_squashfs(raw)
    if not sq:
        raise RuntimeError(f"{src} 不是有效的原厂 rootfs UBI/SquashFS 备份")
    log(f"从 {src} 提取（UBI -> SquashFS {len(sq)} B）")

    with tempfile.NamedTemporaryFile(prefix="hwaccel-ubi-", suffix=".squashfs", delete=False) as tf:
        tf.write(sq)
        tmp = tf.name
    try:
        extract_from_squashfs(tmp, out_dir, missing)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass

    found = {n: os.path.join(out_dir, n) for n in REQUIRED_KO
             if os.path.isfile(os.path.join(out_dir, n))}
    still = [n for n in REQUIRED_KO if n not in found]
    if still:
        log(f"缺少 {len(still)} 个模块: {', '.join(still)}")
    else:
        log(f"已就绪: {len(found)}/{len(REQUIRED_KO)} 个原厂模块 -> {out_dir}")
    return found


def main():
    ap = argparse.ArgumentParser(description="从原厂固件备份 mtd13-rootfsa.bin 提取 hwaccel 所需 .ko")
    ap.add_argument("--from", dest="src", default=None,
                    help="原厂固件备份路径（默认仓库同级 rax3000h-flasher/backup/mtd13-rootfsa.bin）")
    a = ap.parse_args()
    log(f"输出目录: {VENDOR_KO_DIR}")
    found = ensure_vendor_ko(VENDOR_KO_DIR, a.src)
    return 0 if len(found) == len(REQUIRED_KO) else 1


if __name__ == "__main__":
    sys.exit(main())
