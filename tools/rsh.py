#!/usr/bin/env python3
"""在 RAX3000H 上执行命令并回显。

用法:
    python rsh.py "uname -a"
    python rsh.py -f script.sh          # 把本地脚本内容通过 sh 执行
    python rsh.py --push local remote   # 裸二进制直传 + md5 校验
"""
import argparse
import hashlib
import os
import sys

import paramiko

HOST, USER, PW = "192.168.77.1", "root", "root"


def connect():
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(HOST, username=USER, password=PW, timeout=15,
              look_for_keys=False, allow_agent=False)
    return c


def run(c, cmd, timeout=240):
    _, o, e = c.exec_command(cmd, timeout=timeout)
    out = o.read().decode("utf-8", "replace")
    err = e.read().decode("utf-8", "replace")
    rc = o.channel.recv_exit_status()
    if out:
        print(out.rstrip())
    if err.strip():
        print("[stderr]", err.rstrip())
    print(f"[exit {rc}]")
    return rc


def push(c, local, remote, mode=0o755):
    """裸二进制直传（本机 BusyBox 无 base64），md5 校验。"""
    data = open(local, "rb").read()
    want = hashlib.md5(data).hexdigest()
    _, o, _ = c.exec_command(f"mkdir -p {os.path.dirname(remote)}")
    o.channel.recv_exit_status()
    si, so, se = c.exec_command(f"cat > {remote}")
    for i in range(0, len(data), 16384):
        si.write(data[i:i + 16384]); si.flush()
    si.channel.shutdown_write()
    if so.channel.recv_exit_status():
        print("PUSH FAIL", remote, se.read().decode("utf-8", "replace")); return 1
    _, o, _ = c.exec_command(f"chmod {mode:o} {remote}; md5sum {remote}")
    o.channel.recv_exit_status()
    got = o.read().decode("utf-8", "replace").split()[0]
    if got != want:
        print(f"MD5 MISMATCH {remote}: want {want} got {got}"); return 1
    print(f"[pushed {len(data)} B -> {remote}, md5 ok]")
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", nargs="?")
    ap.add_argument("-f", "--file")
    ap.add_argument("--push", nargs=2, metavar=("LOCAL", "REMOTE"))
    ap.add_argument("--mode", default="755")
    a = ap.parse_args()
    c = connect()
    try:
        if a.push:
            return push(c, a.push[0], a.push[1], int(a.mode, 8))
        if a.file:
            remote = "/tmp/.rsh-script.sh"
            if push(c, a.file, remote, 0o755):
                return 1
            return run(c, f"sh {remote}")
        if a.cmd:
            return run(c, a.cmd)
        ap.print_help()
        return 1
    finally:
        c.close()


if __name__ == "__main__":
    sys.exit(main())
