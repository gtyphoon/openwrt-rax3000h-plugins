# 用户态 WireGuard + 原生 LuCI 界面（RAX3000H）

**简体中文** | [English](README.en.md)

给**内核没有 WireGuard、根文件系统只读且没有 overlayfs、装不了 opkg 包**的 OpenWrt 设备，
提供一套用法与原生 OpenWrt **完全一致**的 WireGuard。

装完之后它就是一台正常的 OpenWrt 路由器：

- **网络 → 接口 → 添加新接口 → 协议选「WireGuard VPN」**
- **状态 → WireGuard** 看握手和流量
- 命令行直接敲 `wg`

没有自造菜单、没有私有配置文件、没有 `wg-quick`。配置存在标准的 `/etc/config/network` 里，
和任何一台官方 OpenWrt 一样。

已在 RAX3000H（OpenWrt 25.12.6 / LuCI master / Cortex-A9 soft-float）实机部署并端到端验证。

> 固件本身来自 [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt)。
> 本项目是**跑在该固件上的附加组件**，与其无代码血缘，也不是它的 fork。

---

## 一、开始之前

### 适用设备

- **RAX3000H**（中国移动定制 AX3000），刷了上面那个 OpenWrt 固件
- 其它满足同样约束的设备也可能适用，但二进制是按 **Cortex-A9 soft-float（无 VFP/NEON）**
  静态编译的，换平台前请先看 [第五节](#五为什么需要它) 和 `build/check-vfp.sh`

### 需要什么

| 项 | 要求 |
|---|---|
| 设备可写分区 | `/plugins` 剩余 **≥ 2 MB**（二进制约 1.3 MB + 注入层约 60 KB） |
| 设备 SSH | 能连上，知道 root 密码 |
| 电脑 | Python 3.8+，装一个 `paramiko` |
| 一份 WireGuard 配置 | 服务商给的 `*.conf`，或你自己的服务端公钥 / 端点 |

安装**不需要**设备联网、不需要 opkg、不需要改固件、不需要重新刷机。

---

## 二、安装

### 第 1 步：下载

从 **[Releases](https://github.com/gtyphoon/openwrt-userland-wireguard/releases/latest)**
下载 `wireguard-luci-rax3000h-release.zip` 并解压。

也可以直接 clone 仓库，内容相同：

```sh
git clone https://github.com/gtyphoon/openwrt-userland-wireguard.git
cd openwrt-userland-wireguard
```

### 第 2 步：准备电脑上的 Python 环境

```sh
pip install paramiko
```

### 第 3 步：一条命令装完

在解压出来的目录里执行（把 IP 和密码换成你的）：

```sh
python tools/deploy.py --host 192.168.77.1 --password root
```

Windows 上路径分隔符写成 `tools\deploy.py` 也可以。

**这一条命令会做完所有事**，你不需要先手动拷任何文件：

1. 检测设备上有没有二进制，**没有就自动推送** `bin/wg` 与 `bin/boringtun-cli`
2. 立刻跑一次 `--version` 做 **SIGILL 自检**（确认二进制不含设备不支持的指令）
3. 推送注入层与安装脚本，逐个文件 **md5 校验**
4. 注册开机钩子，把官方 LuCI 组件 **bind mount** 到原生路径
5. 重启 rpcd / uhttpd / netifd，让新协议生效

看到 `== 结果 ==` 下面一排 `ok` 就装好了。重复执行安全。

> 传输走裸二进制直传 + md5，不依赖设备上任何额外工具
> （这台 BusyBox 没有 `base64`/`openssl`，也没有 sftp-server）。

---

## 三、在 LuCI 里建隧道

浏览器打开路由器 → **网络 → 接口 → 添加新接口**：

1. 名称填 `wg0`，协议下拉选 **WireGuard VPN**，提交
2. **最快的方式**：在「常规设置」里点 **导入配置**，把服务商给的 `*.conf` 整个粘进去，
   私钥、地址、对端公钥、预共享密钥、端点、AllowedIPs 会一次性填好
3. 手填也行：
   - **私钥**：你的客户端私钥
   - **IP 地址**：隧道内网地址，如 `10.0.0.2/32`（有 IPv6 就再加一条）
   - **监听端口**：留空即可（客户端不需要固定端口）
   - **MTU**：建议 `1420`
4. 切到 **对端（Peers）** 标签，添加一个 peer：
   公钥、预共享密钥（如有）、允许的 IP、端点主机与端口、`持续保活` 填 `25`
5. **防火墙设置**标签里把接口分配到一个区域（放进 `lan`，或新建一个 `vpn` 区），
   否则流量不会被转发
6. 保存并应用

命令行党可以直接写 UCI，效果完全一样：

```sh
uci set network.wg0=interface
uci set network.wg0.proto='wireguard'
uci set network.wg0.private_key='你的私钥'
uci add_list network.wg0.addresses='10.0.0.2/32'
uci set network.wg0.mtu='1420'
uci add network wireguard_wg0
uci set network.@wireguard_wg0[-1].public_key='对端公钥'
uci add_list network.@wireguard_wg0[-1].allowed_ips='10.0.0.0/24'
uci set network.@wireguard_wg0[-1].endpoint_host='vpn.example.com'
uci set network.@wireguard_wg0[-1].endpoint_port='51820'
uci set network.@wireguard_wg0[-1].persistent_keepalive='25'
uci set network.@wireguard_wg0[-1].route_allowed_ips='1'
uci commit network
ifup wg0
```

---

## 四、验证与日常使用

### 看状态

```sh
wg                          # 和任何 OpenWrt 一样
wg show wg0
```

或浏览器 **状态 → WireGuard**。

### 跑一遍完整自检（只读，不改配置、不重启接口）

```sh
python tools/rsh.py -f tools/verify.sh
```

覆盖 bind mount、原生路径、开机钩子、`wg` 输出、UAPI 时间戳、rpcd 后端、
**源地址绑定**的 v4/v6 连通、前端资源与剩余空间，末行给出「N 项通过 / N 项失败」。
接口刚建好时它会自行等待 netifd 完成 setup 并预热握手，不会误报。

> 自检脚本目前固定检查名为 `wg0` 的接口。用了别的名字，改 `tools/verify.sh` 第 7 行的 `IF=`。

### 怎么确认流量真的走了隧道

**普通 `ping` 不算数**——如果你的路由器本来就挂在对端网络下面，
不开 VPN 也能 ping 通那些地址。要看这三个证据：

```sh
ip route get 10.0.0.1              # 应显示 dev wg0
ping -I 10.0.0.2 10.0.0.1          # 绑定隧道源地址
wg show wg0 transfer               # 收发字节应对称增长
```

### 开机自启

**装完就不用再管了。** `/etc/config` 在持久分区，注入由
`/etc/uci-defaults/zz-wg-luci` 在 netifd 启动**之前**恢复，另有 `@reboot` cron 兜底。
重启后隧道会自动回来。

### 卸载

```sh
python tools/uninstall.py                # 停用并删除部署文件
python tools/uninstall.py --keep-files   # 只停用，保留文件便于随时重装
```

**不修改 `/etc/config` 下任何配置**——接口定义、密钥、peer 全部原样保留，重装后自动恢复。
脚本会比对 `/etc/config` 全部文件的 MD5 并报告是否被改动。

设备上也可直接跑 `sh /plugins/wg/uninstall.sh [--keep-files]`。

### 升级 / 重装

```sh
python tools/deploy.py --host <IP> --password <密码>              # 只更新脚本与页面
python tools/deploy.py --host <IP> --password <密码> --with-bin   # 连二进制一起换（会先停隧道）
```

默认不动设备上已有的二进制，避免无谓中断隧道。

### 不想用 Python？手动安装

把 `bin/` 两个二进制、`files/` 下的 `*.sh` 与 `inject/` 整棵树，
按原结构放到设备的 `/plugins/wg/`，然后：

```sh
chmod +x /plugins/wg/*.sh /plugins/wg/bin/* /plugins/wg/inject/netifd-proto/wireguard.sh
/plugins/wg/install.sh
```

> **手工传文件必须用 `scp -O`。** 这台是 Dropbear，自带 scp 但没有 sftp-server，
> 而 OpenSSH 9.0 起客户端默认走 SFTP，不加 `-O` 会失败。WinSCP 则把协议选成 **SCP**。

---

## 五、为什么需要它

这台设备的限制是硬的，常规办法全部走不通：

| 硬约束 | 实测证据 |
|---|---|
| 内核未编 WireGuard | `ip link add wgtest type wireguard` → `RTNETLINK: Not supported` |
| 无 overlayfs | `/proc/filesystems` 里没有 overlay |
| opkg 装不了包 | 源 404；官方 `arm_cortex-a9` 包是 hard-float，与本机 soft-float ABI 不符 |
| 无 VFP/NEON | `/proc/cpuinfo` Features 无 vfp；含 VFP 指令的二进制一执行就 SIGILL |

所以方案是：**用户态实现（boringtun）负责加密收发**，
**官方 LuCI 组件用 bind mount 注入只读区**（不需要 overlayfs，合并区放 tmpfs，不写 flash）。

`wireguard-go` 在这里用不了——即使 `GOARM=5` 编译出来仍含 453 条 VFP 指令，启动即 SIGILL。

---

## 六、改了什么

改动面刻意压到最小，方便审计和跟上游同步。

**上游二进制补丁 2 个**（都是真 bug，不是绕路）：

1. **wireguard-tools** — 内核没有 wireguard link kind 时，`RTM_GETLINK` 的 kind 过滤会被内核忽略并返回**全部网卡**，
   导致 `wg` 对每个无关网卡报 `Protocol not supported`，且用户态隧道被**打印两遍**。
   改为在回包侧复核 `IFLA_INFO_KIND`。顺带支持 UAPI 的 `own_public_key`，
   使只暴露公钥的用户态实现也能正常显示接口公钥。
2. **boringtun** — UAPI 的 `last_handshake_time_sec` 按规范应是**绝对 Unix 时间戳**，
   但它写的是「握手距今的时长」，于是 `wg show` 与 LuCI 显示「57 years ago」。改为换算成绝对时间。

**本地改动件只有 1 个**：`files/inject/netifd-proto/wireguard.sh`，
基于官方 **openwrt-25.12**（与设备固件同版本），只有两处不同，文件内以 `USERLAND:` 标注：
建链路改调 boringtun、teardown 改停 boringtun。其余（密钥、`syncconf`、地址、路由、
host dependency、renew handler）全部官方原样。

**其余全部官方原样**：两个前端 JS、`menu.json`、`acl.json`、rpcd 的 `luci.wireguard`、`wireguard_watchdog`。

细节与完整验证记录见 [README-LuCI.md](README-LuCI.md)，许可证与分发义务见 [NOTICE.md](NOTICE.md)。

---

## 七、目录结构

```
bin/            预编译 soft-float 静态二进制（wg / boringtun-cli）
patches/        两个上游补丁
src/            已打补丁的上游完整源码（GPL 源码随附）+ PROVENANCE.txt
  ├── wireguard-tools/   1.0.20260223，含本项目改动
  ├── boringtun/         0.7.1，含本项目改动
  └── *.tar.gz           上面两棵树的打包版
build/          从源码复现二进制的脚本 + VFP 安全自检
files/          注入层
  ├── ctl.sh            boringtun 进程与 TUN 生命周期
  ├── wg-boot.sh        bind mount 注入，幂等，支持热更新
  ├── install.sh        一次性安装
  ├── uninstall.sh      一键卸载（不动 /etc/config）
  └── inject/           要落到只读区的官方文件
tools/          deploy.py（推送+安装）、uninstall.py（一键卸载）、
                rsh.py（远程执行/推文件）、verify.sh（只读自检）
ref/            官方源码蓝本，便于 diff
```

重新编译二进制（Linux 上）：`build/build.sh` 会直接用 `src/` 里已打补丁的源码，
不需要联网取源码；产物用 `build/check-vfp.sh` 验证不含 VFP 指令。

---

## 八、已知限制

- **性能**：Cortex-A9 纯软件 ChaCha20-Poly1305，单线程，量级 10–30 Mbps，够做远程管理通道，不适合当主力下载线路
- **没有 `wg-quick`**（原生 OpenWrt 也不装它），一切走 netifd + LuCI
- `/etc` 是 tmpfs，持久区只有 `/plugins`、`/etc/config`、`/etc/uci-defaults`、`/etc/crontabs` 等
- **LuCI master 的 Watchdog 勾选框在 25.12 上是空的**——官方 25.12 的 shell proto 就没实现它，
  不是本项目引入的问题。要用重解析看门狗，按上游做法加 cron：
  `echo '* * * * * /usr/bin/wireguard_watchdog' >> /etc/crontabs/root`

---

## 相关项目与致谢

- [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt) —— 本项目所依附的固件。
  它保留原厂内核与驱动，提供 OpenWrt 25 用户态与 LuCI。没有它就没有本项目的运行环境。
- [cloudflare/boringtun](https://github.com/cloudflare/boringtun) —— 用户态 WireGuard 实现。
- [wireguard-tools](https://git.zx2c4.com/wireguard-tools) —— `wg` 命令行。
- [OpenWrt / LuCI](https://github.com/openwrt/luci) —— 前端、rpcd 与 netifd proto 的上游。

本项目对上述项目的两处上游 bug 做了修改（见 `patches/`），欢迎回馈上游。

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