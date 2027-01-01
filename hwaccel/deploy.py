#!/usr/bin/env python3
"""把硬件加速 LuCI 页面（海思 CFE/LSW PFE 状态、控制与原厂扩展能力）推送到 RAX3000H 并安装。

    python hwaccel/deploy.py --host 192.168.77.1 --password root
    python hwaccel/deploy.py --host 192.168.77.1 --password root --ko-dir /path/to/rootfs/lib
    python hwaccel/deploy.py --no-install     # 只推送

设备根文件系统只读且无 overlayfs，走与 WireGuard / MaoFan / DDNS 相同的
bind mount 注入。基础加速驱动（hi_kcfe_lrn / hi_lsw_pfe 等）由原厂固件加载。

原厂扩展模块（CPU 调频、温控、L3/组播/VXLAN/HSLINK）的 .ko 版权归设备厂商，
本仓库与 Release 不随附。脚本会自动在以下位置寻找这 12 个 .ko：
  1. --ko-dir（会递归查找；直接指向原厂解包目录即可，无需复制）
  2. 环境变量 HWACCEL_KO_DIR
  3. hwaccel/vendor-ko/
  4. 仓库同级目录 ../原厂固件分析/modules/ 与 ../rax3000h-flasher/backup/
找不到时自动调用 extract_vendor_ko.py，从本机原厂备份（mtd13-rootfsa.bin、解包
rootfs / tar / squashfs）提取到 hwaccel/vendor-ko/（已在 .gitignore）。仍找不到则
只安装基础页面与实时驾驶舱，扩展能力显示未加载。
传输为裸二进制直传 + md5 校验，不依赖远端额外工具。
"""
import argparse
import hashlib
import os
import sys

import paramiko

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
from extract_vendor_ko import REQUIRED_KO, ensure_vendor_ko  # noqa: E402

INJ = os.path.join(HERE, "inject")

DEFAULT_KO_DIRS = [
    os.path.join(HERE, "vendor-ko"),
    os.path.normpath(os.path.join(HERE, "..", "..", "原厂固件分析", "modules")),
]


def connect(host, user, pw):
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(host, username=user, password=pw, timeout=15,
              look_for_keys=False, allow_agent=False)
    return c


def run(c, cmd, timeout=300):
    _, o, e = c.exec_command(cmd, timeout=timeout)
    out = o.read().decode("utf-8", "replace")
    err = e.read().decode("utf-8", "replace")
    rc = o.channel.recv_exit_status()
    if out.strip():
        print(out.rstrip())
    if err.strip():
        print("[stderr]", err.rstrip())
    return rc, out


def push(c, local, remote, mode):
    data = open(local, "rb").read()
    want = hashlib.md5(data).hexdigest()
    _, o, _ = c.exec_command(f"mkdir -p {os.path.dirname(remote)}")
    o.channel.recv_exit_status()
    si, so, se = c.exec_command(f"cat > {remote}")
    for i in range(0, len(data), 16384):
        si.write(data[i:i + 16384]); si.flush()
    si.channel.shutdown_write()
    if so.channel.recv_exit_status():
        raise RuntimeError(f"push failed {remote}: {se.read().decode('utf-8', 'replace')}")
    _, o, _ = c.exec_command(f"chmod {mode:o} {remote}; md5sum {remote}")
    o.channel.recv_exit_status()
    got = o.read().decode("utf-8", "replace").split()[0]
    if got != want:
        raise RuntimeError(f"md5 mismatch {remote}")


def find_ko_files(ko_dir):
    if ko_dir:
        bases = [ko_dir]
    else:
        bases = []
        env = os.environ.get("HWACCEL_KO_DIR")
        if env:
            bases.append(env)
        bases.extend(DEFAULT_KO_DIRS)
    found = {}
    for base in bases:
        if not base or not os.path.isdir(base):
            continue
        for dirpath, _, names in os.walk(base):
            for n in names:
                if n in REQUIRED_KO and n not in found:
                    found[n] = os.path.join(dirpath, n)
    return found


def collect(ko_dir):
    items = []
    for n in sorted(os.listdir(HERE)):
        p = os.path.join(HERE, n)
        if os.path.isfile(p) and n.endswith(".sh"):
            items.append((p, f"/plugins/hwaccel/{n}", 0o755))
    for dirpath, _, names in os.walk(INJ):
        for n in sorted(names):
            p = os.path.join(dirpath, n)
            rel = os.path.relpath(p, INJ).replace("\\", "/")
            items.append((p, f"/plugins/hwaccel/inject/{rel}", 0o644))
    ko = find_ko_files(ko_dir)
    for n in REQUIRED_KO:
        if n in ko:
            items.append((ko[n], f"/plugins/hwaccel/ko/{n}", 0o644))
    return items, ko


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="192.168.77.1")
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default="root")
    ap.add_argument("--ko-dir", default=None,
                    help="原厂 .ko 所在目录（递归查找）；默认自动搜索 vendor-ko / 原厂分析目录，缺失时自动提取")
    ap.add_argument("--no-extract-ko", action="store_true",
                    help="禁止自动从本机原厂固件备份提取 .ko 到 hwaccel/vendor-ko/")
    ap.add_argument("--no-install", action="store_true")
    a = ap.parse_args()

    if a.ko_dir and not os.path.isdir(a.ko_dir):
        ap.error(f"--ko-dir 不存在: {a.ko_dir}")

    if not a.ko_dir and not a.no_extract_ko:
        probe = find_ko_files(None)
        if len(probe) < len(REQUIRED_KO):
            print("=== 自动提取原厂扩展模块 ===")
            try:
                ensure_vendor_ko(os.path.join(HERE, "vendor-ko"))
            except Exception as e:
                print(f"  自动提取失败: {e}")
            print()

    c = connect(a.host, a.user, a.password)
    print(f"connected {a.user}@{a.host}\n")

    items, ko = collect(a.ko_dir)
    missing = [n for n in REQUIRED_KO if n not in ko]
    print(f"=== 推送 {len(items)} 个文件 ===")
    for local, remote, mode in items:
        push(c, local, remote, mode)
        print(f"  {remote}  ({os.path.getsize(local)} B, md5 ok)")
    print("  全部 md5 校验通过")
    if missing:
        print(f"  提示: 未找到 {len(missing)} 个原厂扩展模块 ({', '.join(missing)})；")
        print("        基础页面可用，调频/温控/L3/组播/VXLAN/HSLINK 等扩展能力将跳过。")
        print("        将原厂固件中的 .ko 放到 hwaccel/vendor-ko/ 或传 --ko-dir 后重试。")
    else:
        print(f"  原厂扩展模块: {len(ko)}/{len(REQUIRED_KO)} 个（仅推送到设备，不进入仓库）")

    if not a.no_install:
        print("\n=== 安装 ===")
        run(c, "/plugins/hwaccel/install.sh")

    c.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
