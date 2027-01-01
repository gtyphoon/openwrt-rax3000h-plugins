#!/usr/bin/env python3
"""从自己的原厂固件备份/解包目录中提取 hwaccel 所需的 12 个原厂 .ko 到 hwaccel/vendor-ko/。

不随仓库分发 .ko（版权归设备厂商）；本脚本只在本机从用户自己的原厂固件中提取，
输出目录 hwaccel/vendor-ko/ 已加入 .gitignore，deploy.py 会自动读取并推送到设备。

支持的输入（--from，可重复）：
  - 已解包的原厂 rootfs 目录（递归查找这 12 个 .ko）
  - 含 .ko 的目录（如 原厂固件分析/modules）
  - rootfsa-rootfs.tar.gz / .tar（从 tar 中只取这 12 个文件）
  - rootfsa.squashfs / 原厂 mtd13-rootfsa.bin（UBI 卷内 SquashFS）
  - 原厂分区备份目录（如 rax3000h-flasher/backup）
不指定 --from 时，自动查找仓库同级的原厂备份/解包目录。

SquashFS 需要 unsquashfs：Linux 安装 squashfs-tools；Windows 自动调用 WSL 里的
unsquashfs。也可直接使用已解包的 tar.gz 或目录，完全不需要 unsquashfs。
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
PARENT = os.path.dirname(REPO)
DEFAULT_OUT = os.path.join(HERE, "vendor-ko")

# 与 vendor-extra.sh / deploy.py 保持一致的 12 个模块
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

DEFAULT_SOURCES = [
    os.path.join(PARENT, "rax3000h-flasher", "backup", "mtd13-rootfsa.bin"),
    os.path.join(PARENT, "原厂固件分析", "extracted", "rootfsa.squashfs"),
    os.path.join(PARENT, "原厂固件分析", "extracted", "rootfsa-rootfs.tar.gz"),
    os.path.join(PARENT, "原厂固件分析", "modules"),
]


def log(msg):
    print(msg, flush=True)


def missing_names(out_dir, force=False):
    if force:
        return list(REQUIRED_KO)
    return [n for n in REQUIRED_KO if not os.path.isfile(os.path.join(out_dir, n))]


def write_ko(out_dir, name, data):
    os.makedirs(out_dir, exist_ok=True)
    dst = os.path.join(out_dir, name)
    with open(dst, "wb") as f:
        f.write(data)
    log(f"  + {name} ({len(data)} B)")


# ---------- SquashFS (native unsquashfs 或 Windows WSL 里的 unsquashfs) ----------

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
        "需要 unsquashfs：Linux 请安装 squashfs-tools；Windows 请在 WSL 里安装 squashfs-tools，"
        "或改用已解包的 rootfs 目录 / rootfsa-rootfs.tar.gz"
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
    # -no-exit-code 通常返回 0；即使返回非零，只要目标文件全部落盘就继续
    if r.returncode != 0 and not os.path.isdir(dest_dir):
        raise RuntimeError(f"unsquashfs 失败: {r.stderr.strip()[:300]}")


def extract_from_squashfs(image_path, out_dir, missing, force=False):
    """只提取 12 个 .ko（不整包解出 rootfs，也不碰设备节点）。"""
    if not missing:
        return 0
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
    """从原厂 rootfs UBI 分区备份里按 UBI EC/VID 头重组出 SquashFS 字节。

    只实现本机备份需要的静态/动态卷读取：按 vol_id/lnum 收集、同 lnum 取 sqnum 最大、
    校验 VID CRC 与静态数据 CRC，最后取以 hsqs 开头的卷并按 bytes_used 截断。
    """
    PEB = 131072
    found = None
    for base_off in range(0, len(raw) - PEB + 1, PEB):
        blk = raw[base_off:base_off + PEB]
        if blk[:4] != b"UBI#":
            continue
        if len(blk) < 64 or blk[4] != 1:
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
        copy_flag = vid[6]
        vol_id = struct.unpack_from(">I", vid, 8)[0]
        lnum = struct.unpack_from(">I", vid, 12)[0]
        if lnum == 0xFFFFFFFF or vol_id >= 128:
            continue
        if copy_flag != 0:
            # 只处理普通块；保留 copy_flag=1 的块也可以，但本备份没有
            pass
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
        vols = found if found is not None else {}
        vol = vols.setdefault(vol_id, {})
        prev = vol.get(lnum)
        if prev is None or sqnum > prev[0]:
            vol[lnum] = (sqnum, data)
        found = vols
    if not found:
        return None
    for vol_id in sorted(found):
        vol = found[vol_id]
        if sorted(vol) != list(range(len(vol))):
            continue
        data = b"".join(vol[i][1] for i in sorted(vol))
        if data[:4] != b"hsqs":
            continue
        size = struct.unpack_from("<Q", data, 40)[0]
        if size <= len(data):
            return data[:size]
    return None


def extract_from_raw_bin(path, out_dir, missing):
    with open(path, "rb") as f:
        raw = f.read()
    if raw[:4] == b"hsqs":
        return extract_from_squashfs(path, out_dir, missing)
    with tempfile.NamedTemporaryFile(prefix="hwaccel-ubi-", suffix=".squashfs", delete=False) as tf:
        sq = extract_ubi_squashfs(raw)
        if sq is None:
            os.unlink(tf.name)
            return 0
        tf.write(sq)
        tmp = tf.name
    try:
        log(f"  UBI -> SquashFS {len(sq)} B")
        return extract_from_squashfs(tmp, out_dir, missing)
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass


# ---------- tar / 已解包目录 ----------

def extract_from_tar(path, out_dir, missing):
    want = set(missing)
    n = 0
    try:
        tf = tarfile.open(path, "r:*")
    except (tarfile.TarError, OSError):
        return 0
    with tf:
        for m in tf:
            if not m.isfile():
                continue
            base = os.path.basename(m.name)
            if base in want:
                f = tf.extractfile(m)
                if f is not None:
                    write_ko(out_dir, base, f.read())
                    want.discard(base)
                    n += 1
            if not want:
                break
    return n


def extract_from_dir(path, out_dir, missing, force=False, skip_dir=None):
    """先找目录里的 .ko，不够再找目录里的 rootfs 备份/tar/squashfs。"""
    want = set(missing)
    n = 0
    for root, dirs, files in os.walk(path):
        if skip_dir and os.path.abspath(root).startswith(os.path.abspath(skip_dir) + os.sep):
            continue
        for name in files:
            if name in want:
                src = os.path.join(root, name)
                try:
                    with open(src, "rb") as f:
                        write_ko(out_dir, name, f.read())
                    n += 1
                    want.discard(name)
                except OSError:
                    pass
        if not want:
            return n
    # 再找 rootfs 备份文件
    candidates = []
    for root, dirs, files in os.walk(path):
        if skip_dir and os.path.abspath(root).startswith(os.path.abspath(skip_dir) + os.sep):
            continue
        for name in files:
            low = name.lower()
            if low.endswith((".squashfs", ".tar.gz", ".tgz", ".tar")):
                if "rootfs" in low or low.endswith(".squashfs"):
                    candidates.append(os.path.join(root, name))
            elif low.endswith((".bin", ".ubi")) and ("rootfs" in low or "mtd13" in low):
                candidates.append(os.path.join(root, name))
    for c in sorted(candidates):
        if not want:
            break
        try:
            n += extract_from_file(c, out_dir, sorted(want))
            want = set(missing_names(out_dir, force=False))
        except Exception as e:
            log(f"  ! {os.path.basename(c)}: {e}")
    return n


def extract_from_file(path, out_dir, missing):
    low = path.lower()
    if low.endswith((".tar.gz", ".tgz", ".tar")):
        return extract_from_tar(path, out_dir, missing)
    if low.endswith(".squashfs"):
        return extract_from_squashfs(path, out_dir, missing)
    if low.endswith(".ko"):
        base = os.path.basename(path)
        if base in missing:
            with open(path, "rb") as f:
                write_ko(out_dir, base, f.read())
            return 1
        return 0
    # 其余按 .bin/.ubi 内容判断（SquashFS 或 UBI）
    return extract_from_raw_bin(path, out_dir, missing)


def ensure_vendor_ko(out_dir=DEFAULT_OUT, sources=None, force=False):
    """把缺失的原厂 .ko 提取到 out_dir；返回最终找到的 {name: path}。"""
    os.makedirs(out_dir, exist_ok=True)
    missing = missing_names(out_dir, force=force)
    if not missing:
        return {n: os.path.join(out_dir, n) for n in REQUIRED_KO}

    srcs = list(sources) if sources else list(DEFAULT_SOURCES)
    existing_srcs = [s for s in srcs if os.path.exists(s)]
    if not existing_srcs:
        log("未找到可用的原厂固件来源；可用 --from 指定原厂备份/解包目录，或手动放置 .ko。")
        return {n: os.path.join(out_dir, n) for n in REQUIRED_KO
                if os.path.isfile(os.path.join(out_dir, n))}

    for src in existing_srcs:
        missing = missing_names(out_dir, force=force)
        if not missing:
            break
        try:
            if os.path.isdir(src):
                extract_from_dir(src, out_dir, missing, force=force, skip_dir=out_dir)
            elif os.path.isfile(src):
                log(f"从 {src} 提取…")
                extract_from_file(src, out_dir, missing)
        except Exception as e:
            log(f"  ! {src}: {e}")

    found = {n: os.path.join(out_dir, n) for n in REQUIRED_KO
             if os.path.isfile(os.path.join(out_dir, n))}
    still = [n for n in REQUIRED_KO if n not in found]
    if still:
        log(f"缺少 {len(still)} 个模块: {', '.join(still)}")
    else:
        log(f"已就绪: {len(found)}/{len(REQUIRED_KO)} 个原厂模块 -> {out_dir}")
    return found


def main():
    ap = argparse.ArgumentParser(description="从自己的原厂固件提取 hwaccel 所需的 12 个 .ko")
    ap.add_argument("--from", dest="srcs", action="append", default=None,
                    help="原厂固件备份/解包目录/压缩包/squashfs/UBI .bin（可重复）")
    ap.add_argument("--out", default=DEFAULT_OUT, help="输出目录（默认 hwaccel/vendor-ko）")
    ap.add_argument("--force", action="store_true", help="覆盖已存在的 .ko")
    a = ap.parse_args()
    log(f"输出目录: {a.out}")
    found = ensure_vendor_ko(a.out, a.srcs, force=a.force)
    return 0 if len(found) == len(REQUIRED_KO) else 1


if __name__ == "__main__":
    sys.exit(main())
