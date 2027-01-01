# RAX3000H 用户态 WireGuard（原生 LuCI 界面）

给**内核没有 WireGuard、根文件系统只读且没有 overlayfs、装不了 opkg 包**的 OpenWrt 设备，
提供一套用法与原生 OpenWrt **完全一致**的 WireGuard。

装完之后就是正常的 OpenWrt：

- **网络 → 接口 → 添加新接口 → 协议选「WireGuard VPN」**
- **状态 → WireGuard**
- 命令行直接敲 `wg`

已在 RAX3000H（OpenWrt 25.12.6 / LuCI master / Cortex-A9 soft-float）实机部署并端到端验证。

固件本身来自 [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt)，
本项目是**跑在该固件上的附加组件**，与其无代码血缘，也不是它的 fork。

---

## 为什么需要它

| 硬约束 | 实测证据 |
|---|---|
| 内核未编 WireGuard | `ip link add wgtest type wireguard` → `RTNETLINK: Not supported` |
| 无 overlayfs | `/proc/filesystems` 无 overlay |
| opkg 装不了包 | 源 404；官方 `arm_cortex-a9` 包是 hard-float，与本机 soft-float ABI 不符 |
| 无 VFP/NEON | `/proc/cpuinfo` Features 无 vfp；含 VFP 指令的二进制一执行就 SIGILL |

所以要用户态实现（boringtun）+ 把官方 LuCI 组件注入只读区（bind mount，不需要 overlayfs）。

---

## 快速开始

下载完整发布包（含二进制、注入层、工具、构建脚本与已打补丁的上游源码）：
**[Releases → wireguard-luci-rax3000h-release.zip](https://github.com/gtyphoon/openwrt-userland-wireguard/releases/latest)**。
也可以直接 clone 本仓库，内容相同。

设备需已有 `/plugins/wg/bin/wg` 与 `/plugins/wg/bin/boringtun-cli`
（本仓库 `bin/` 提供预编译版；`src/` 是打了补丁的完整上游源码，
`build/build.sh` 可直接用它复现，无需联网取源码）。

```powershell
# 电脑上，一条命令推送并安装
python tools\deploy.py --host 192.168.77.1 --password root
```

设备上还没有二进制时会**自动补推**，不需要额外加 flag。
只有想强制重推二进制（升级）时才用 `--with-bin`；已有二进制时默认不动它，避免无谓停隧道。

或手动：把 `files/` 下的 `*.sh` 与 `inject/` 整棵树按原结构放到 `/plugins/wg/`，然后

> 手工传文件用 `scp -O`（**必须加 `-O`**）。这台是 Dropbear，自带 scp 但没有 sftp-server，
> 而 OpenSSH 9.0 起客户端默认走 SFTP，不加 `-O` 会失败。WinSCP 则把协议选成 SCP。

```sh
chmod +x /plugins/wg/*.sh /plugins/wg/inject/netifd-proto/wireguard.sh
/plugins/wg/install.sh
```

装完在 LuCI 里建接口即可，与其它 OpenWrt 无异。开机自动恢复，无需再操作。

装完想确认是否一切就位，跑只读自检（不改配置、不重启接口）：

```powershell
python tools\rsh.py -f tools\verify.sh
```

覆盖 bind mount、原生路径、开机钩子、`wg` 输出、UAPI 时间戳、rpcd 后端、
源地址绑定的 v4/v6 连通、前端资源与剩余空间，末行给出「N 项通过 / N 项失败」。
接口刚建好时会自行等待 netifd 完成 setup 并预热握手，不会误报。

## 一键卸载

```powershell
python tools\uninstall.py                # 停用并删除部署文件（保留 backup/）
python tools\uninstall.py --keep-files   # 只停用，保留文件便于随时重装
```

**不修改 `/etc/config` 下任何配置**——接口定义、密钥、peer 全部原样保留，
重装后自动恢复。脚本会比对 `/etc/config` 全部文件的 MD5 并报告是否被改动。

设备上也可直接跑 `sh /plugins/wg/uninstall.sh [--keep-files]`。

---

## 改了什么

**上游二进制补丁 2 个**（都是真 bug，不是绕路）：

1. `wireguard-tools` — 内核没有 wireguard link kind 时，`RTM_GETLINK` 的 kind 过滤会被内核忽略并返回**全部网卡**，
   导致 `wg` 对每个无关网卡报 `Protocol not supported`，且用户态隧道被**打印两遍**。
   改为在回包侧复核 `IFLA_INFO_KIND`。顺带支持 UAPI 的 `own_public_key`，
   使只暴露公钥的用户态实现也能正常显示接口公钥。
2. `boringtun` — UAPI 的 `last_handshake_time_sec` 按规范应是**绝对 Unix 时间戳**，
   但它写的是「握手距今的时长」，于是 `wg show` 与 LuCI 显示「57 years ago」。改为换算成绝对时间。

**本地改动件 1 个**：`files/inject/netifd-proto/wireguard.sh`，
基于官方 **25.12**（与设备固件同版本），只有两处不同，文件内以 `USERLAND:` 标注：
建链路改调 boringtun、teardown 改停 boringtun。其余（密钥、`syncconf`、地址、路由、
host dependency、renew handler）全部官方原样。

**其余全部官方原样**：两个前端 JS、menu.json、acl.json、rpcd 的 `luci.wireguard`、`wireguard_watchdog`。

细节与验证结果见 [README-LuCI.md](README-LuCI.md)，许可证与分发义务见 [NOTICE.md](NOTICE.md)。

---

## 目录

```
bin/            预编译 soft-float 静态二进制（wg / boringtun-cli）
patches/        两个上游补丁
src/            已打补丁的上游完整源码（GPL 源码随附）+ PROVENANCE.txt
  ├── wireguard-tools/   1.0.20260223，含本项目改动
  ├── boringtun/         0.7.1，含本项目改动
  └── *.tar.gz           上面两棵树的打包版，供 Release 附件用
build/          从上游源码复现二进制的脚本 + VFP 安全自检
files/          注入层
  ├── ctl.sh            boringtun 进程与 TUN 生命周期
  ├── wg-boot.sh        bind mount 注入，幂等，支持热更新
  ├── install.sh        一次性安装
  ├── uninstall.sh      一键卸载（不动 /etc/config）
  └── inject/           要落到只读区的文件
tools/          deploy.py（推送+安装）、uninstall.py（一键卸载）、
                rsh.py（远程执行/推文件）、verify.sh（只读验收自检）
ref/            官方源码蓝本，便于 diff
```

---

## 已知限制

- 性能：Cortex-A9 纯软件 ChaCha20-Poly1305，单线程，量级 10–30 Mbps，够做远程管理通道
- 没有 `wg-quick`（原生 OpenWrt 也不装它），一切走 netifd + LuCI
- `/etc` 是 tmpfs，持久区只有 `/plugins`、`/etc/config`、`/etc/uci-defaults`、`/etc/crontabs` 等
- LuCI master 的 **Watchdog 勾选框在 25.12 上是空的**——官方 25.12 的 shell proto 就没实现它，
  不是本项目引入的问题。要用重解析看门狗，按上游做法加 cron：
  `echo '* * * * * /usr/bin/wireguard_watchdog' >> /etc/crontabs/root`

---

## 相关项目与致谢

- [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt) —— 本项目所依附的固件。
  它保留原厂内核与驱动，提供 OpenWrt 25 用户态与 LuCI。没有它就没有本项目的运行环境。
- [cloudflare/boringtun](https://github.com/cloudflare/boringtun) —— 用户态 WireGuard 实现。
- [wireguard-tools](https://git.zx2c4.com/wireguard-tools) —— `wg` 命令行。
- [OpenWrt / LuCI](https://github.com/openwrt/luci) —— 前端、rpcd 与 netifd proto 的上游。

本项目对上述项目的两处上游 bug 提交了修改（见 `patches/`），欢迎回馈上游。

## 许可证

本项目自身的脚本、注入层、构建工具与文档采用 **MIT**（见 `LICENSE`）。

仓库内捆绑的第三方组件**各自保留原许可**，不被 MIT 覆盖：
`wg` 与 wireguard-tools 源码为 **GPL-2.0**，boringtun 为 **BSD-3-Clause**，
LuCI 组件与 netifd proto 为 **Apache-2.0**，`wireguard_watchdog` 为 **GPL-2.0**。
完整组件表与分发义务见 [NOTICE.md](NOTICE.md)。

> `src/` 已随仓库提供打好补丁的完整上游源码，满足 GPLv2 第 3 条的源码随附要求。

## 免责声明

非官方个人项目，与设备厂商、OpenWrt 官方及上述上游项目均无隶属关系。
修改路由器系统有风险，请自行备份并确认设备型号。使用本项目造成的后果由使用者承担。