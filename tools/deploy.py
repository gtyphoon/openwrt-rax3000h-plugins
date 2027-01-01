#!/usr/bin/env python3
"""把用户态 WireGuard 的 LuCI 适配层推送到 RAX3000H 并安装。

    python deploy.py                 # 推送脚本/页面 + 安装（设备上缺二进制时自动补推）
    python deploy.py --with-bin      # 强制重推 bin/ 下的两个二进制（升级用）
    python deploy.py --no-install    # 只推送
    python deploy.py --host x --password y

传输走裸二进制 cat + md5 校验：不依赖远端任何额外二进制，逐个文件校验。
本机 BusyBox 没有 base64/uudecode/openssl，也没有 sftp-server（SFTP 不可用）；
但 Dropbear 自带 scp，手工传文件可以用 `scp -O`（OpenSSH 9.0+ 默认走 SFTP，需 -O）。
exec channel 不分配 PTY，二进制可原样落盘。

默认不动设备上已有的二进制；加 --with-bin 强制重推（会先停隧道）。
设备上根本没有二进制时会自动补推，不需要记得加 flag。
"""
import argparse
import hashlib
import os
import sys

import paramiko

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
FILES_DIR = os.path.join(ROOT, "files")


def connect(host, user, pw):
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(host, username=user, password=pw, timeout=15,
              look_for_keys=False, allow_agent=False)
    return c


def run(c, cmd, timeout=300, echo=True):
    _, o, e = c.exec_command(cmd, timeout=timeout)
    out = o.read().decode("utf-8", "replace")
    err = e.read().decode("utf-8", "replace")
    rc = o.channel.recv_exit_status()
    if echo:
        if out.strip():
            print(out.rstrip())
        if err.strip():
            print("[stderr]", err.rstrip())
    return rc, out


def push(c, local, remote, mode):
    """裸二进制直传。

    本机 BusyBox 没有 base64/uudecode/openssl，只有 cat。
    exec channel 默认不分配 PTY，无行规程转换，二进制可原样落盘。
    传完用 md5sum 校验。
    """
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
        raise RuntimeError(f"md5 mismatch {remote}: want {want} got {got}")

    print(f"  {remote}  ({len(data)} B, md5 ok)")


def collect():
    """files/ 下的顶层 .sh 与 inject/ 整棵树"""
    items = []
    for name in sorted(os.listdir(FILES_DIR)):
        p = os.path.join(FILES_DIR, name)
        if os.path.isfile(p) and name.endswith(".sh"):
            items.append((p, f"/plugins/wg/{name}", 0o755))
    inj = os.path.join(FILES_DIR, "inject")
    for dirpath, _, names in os.walk(inj):
        for n in sorted(names):
            p = os.path.join(dirpath, n)
            rel = os.path.relpath(p, inj).replace("\\", "/")
            mode = 0o755 if n.endswith(".sh") else 0o644
            items.append((p, f"/plugins/wg/inject/{rel}", mode))
    return items


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="192.168.77.1")
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default="root")
    ap.add_argument("--no-install", action="store_true")
    ap.add_argument("--with-bin", action="store_true",
                    help="同时推送 bin/ 下的 wg 与 boringtun-cli（会先停隧道）")
    a = ap.parse_args()

    c = connect(a.host, a.user, a.password)
    print(f"connected {a.user}@{a.host}\n")

    bindir = os.path.join(ROOT, "bin")
    names = ["wg", "boringtun-cli"]

    # 设备上是否已有可执行的二进制。缺了就自动补推，
    # 免得默认模式推完脚本却在 install.sh 的「文件不全」处中止。
    _, out = run(c, "for n in wg boringtun-cli; do "
                    "[ -x /plugins/wg/bin/$n ] || echo MISS; done", echo=False)
    remote_missing = "MISS" in out

    if a.with_bin or remote_missing:
        missing = [n for n in names if not os.path.isfile(os.path.join(bindir, n))]
        if missing:
            print(f"bin/ 缺少 {missing}，先跑 build/build.sh 或放入预编译二进制")
            return 1
        if remote_missing and not a.with_bin:
            print("=== 设备上缺少二进制，自动补推（等价 --with-bin）===")
        print("=== 停隧道（替换运行中的二进制必须先停）===")
        run(c, "ifdown wg0 2>/dev/null; sleep 2; "
               "/plugins/wg/ctl.sh stop wg0 2>/dev/null; sleep 1; "
               "pidof boringtun-cli || echo 'boringtun 已停'")
        print("\n=== 推送二进制 ===")
        for n in names:
            push(c, os.path.join(bindir, n), f"/plugins/wg/bin/{n}", 0o755)
        print("\n=== SIGILL 自检 ===")
        rc, out = run(c, "/plugins/wg/bin/wg --version && "
                         "/plugins/wg/bin/boringtun-cli --version")
        if rc:
            print("二进制无法执行（可能含 VFP 指令），中止")
            return 1

    print("\n=== 推送 ===")
    for local, remote, mode in collect():
        push(c, local, remote, mode)

    if not a.no_install:
        print("\n=== 安装 ===")
        run(c, "/plugins/wg/install.sh")

    c.close()


if __name__ == "__main__":
    sys.exit(main())
