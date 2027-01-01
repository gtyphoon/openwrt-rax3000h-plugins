#!/usr/bin/env python3
"""把 MaoFan 主题 + 仪表盘推送到 RAX3000H 并安装。

    python maofan/deploy.py --host 192.168.77.1 --password root
    python maofan/deploy.py --no-install     # 只推送

设备根文件系统只读且无 overlayfs，opkg/apk 装不了包，
因此走与 WireGuard 相同的 bind mount 注入。
传输为裸二进制直传 + md5 校验，不依赖远端额外工具。
"""
import argparse
import hashlib
import os
import sys

import paramiko

HERE = os.path.dirname(os.path.abspath(__file__))
INJ = os.path.join(HERE, "inject")
OVR = os.path.join(HERE, "overrides")   # 本机覆盖文件（inject 保持上游原样）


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
        raise RuntimeError(f"push failed {remote}: {se.read().decode('utf-8','replace')}")
    _, o, _ = c.exec_command(f"chmod {mode:o} {remote}; md5sum {remote}")
    o.channel.recv_exit_status()
    got = o.read().decode("utf-8", "replace").split()[0]
    if got != want:
        raise RuntimeError(f"md5 mismatch {remote}")


EXEC_NAMES = {"maofan-run", "maofan-upgrade.sh", "maofan", "maofan-collector"}


def collect():
    items = []
    for n in sorted(os.listdir(HERE)):
        p = os.path.join(HERE, n)
        if os.path.isfile(p) and n.endswith(".sh"):
            items.append((p, f"/plugins/maofan/{n}", 0o755))
    for dirpath, _, names in os.walk(INJ):
        for n in sorted(names):
            p = os.path.join(dirpath, n)
            rel = os.path.relpath(p, INJ).replace("\\", "/")
            mode = 0o755 if (n.endswith(".sh") or n in EXEC_NAMES) else 0o644
            items.append((p, f"/plugins/maofan/inject/{rel}", mode))
    for dirpath, _, names in os.walk(OVR):
        for n in sorted(names):
            p = os.path.join(dirpath, n)
            rel = os.path.relpath(p, OVR).replace("\\", "/")
            items.append((p, f"/plugins/maofan/overrides/{rel}", 0o644))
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
    print(f"  全部 md5 校验通过")

    if not a.no_install:
        print("\n=== 安装 ===")
        run(c, "/plugins/maofan/install.sh")

    c.close()


if __name__ == "__main__":
    sys.exit(main())