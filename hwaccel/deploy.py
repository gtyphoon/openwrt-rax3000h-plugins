#!/usr/bin/env python3
"""把硬件加速 LuCI 页面（海思 CFE/LSW PFE 状态与控制）推送到 RAX3000H 并安装。

    python hwaccel/deploy.py --host 192.168.77.1 --password root
    python hwaccel/deploy.py --no-install     # 只推送

设备根文件系统只读且无 overlayfs，走与 WireGuard / MaoFan / DDNS 相同的
bind mount 注入。本模块不包含任何内核模块：硬件加速驱动已由原厂固件加载，
本模块只通过 /proc/hsan 接口读取状态并写入开关/清流表等控制项。
传输为裸二进制直传 + md5 校验，不依赖远端额外工具。
"""
import argparse
import hashlib
import os
import sys

import paramiko

HERE = os.path.dirname(os.path.abspath(__file__))
INJ = os.path.join(HERE, "inject")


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


def collect():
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
    return items


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="192.168.77.1")
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default="root")
    ap.add_argument("--no-install", action="store_true")
    a = ap.parse_args()

    c = connect(a.host, a.user, a.password)
    print(f"connected {a.user}@{a.host}\n")

    items = collect()
    print(f"=== 推送 {len(items)} 个文件 ===")
    for local, remote, mode in items:
        push(c, local, remote, mode)
        print(f"  {remote}  ({os.path.getsize(local)} B, md5 ok)")
    print("  全部 md5 校验通过")

    if not a.no_install:
        print("\n=== 安装 ===")
        run(c, "/plugins/hwaccel/install.sh")

    c.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
