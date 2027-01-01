#!/usr/bin/env python3
"""一键卸载 RAX3000H 上的用户态 WireGuard。

    python uninstall.py                  # 停用并删除部署文件（保留 backup/）
    python uninstall.py --keep-files     # 只停用，保留文件便于随时重装
    python uninstall.py --host x --password y

**不修改 /etc/config 下任何配置**：接口定义、密钥、peer 全部原样保留，
重装后自动恢复。脚本会自动比对 /etc/config 全部文件的 MD5 并报告。
"""
import argparse
import os
import sys

import paramiko

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPT = os.path.join(ROOT, "files", "uninstall.sh")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="192.168.77.1")
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default="root")
    ap.add_argument("--keep-files", action="store_true",
                    help="只停用注入，保留 /plugins/wg 下的文件")
    a = ap.parse_args()

    if not os.path.isfile(SCRIPT):
        print(f"找不到 {SCRIPT}")
        return 1
    data = open(SCRIPT, "rb").read()

    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(a.host, username=a.user, password=a.password, timeout=15,
              look_for_keys=False, allow_agent=False)
    print(f"connected {a.user}@{a.host}\n")

    # 传到 /tmp 执行：脚本要删 /plugins/wg，不能边读边删自身
    remote = "/tmp/.wg-uninstall-push.sh"
    si, so, se = c.exec_command(f"cat > {remote}")
    for i in range(0, len(data), 16384):
        si.write(data[i:i + 16384]); si.flush()
    si.channel.shutdown_write()
    if so.channel.recv_exit_status():
        print("推送失败:", se.read().decode("utf-8", "replace"))
        c.close()
        return 1

    args = " --keep-files" if a.keep_files else ""
    _, o, e = c.exec_command(f"sh {remote}{args}", timeout=300)
    out = o.read().decode("utf-8", "replace")
    err = e.read().decode("utf-8", "replace")
    rc = o.channel.recv_exit_status()
    if out.strip():
        print(out.rstrip())
    if err.strip():
        print("[stderr]", err.rstrip())
    c.exec_command(f"rm -f {remote}")
    c.close()
    return rc


if __name__ == "__main__":
    sys.exit(main())