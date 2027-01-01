# 用户态 WireGuard + 原生 LuCI 界面（RAX3000H）

> 仓库 [openwrt-rax3000h-plugins](../README.md) 中的 WireGuard 模块，另外还有 [MaoFan 主题](../maofan/README.md) 与 [DDNS](../ddns/README.md)。

**简体中文** | [English](README.en.md)

给**内核没有 WireGuard、根只读无 overlayfs、装不了 opkg 包**的 OpenWrt 设备，
提供用法与官方 OpenWrt **完全一致**的 WireGuard。

装完就是一台正常的 OpenWrt：

- **网络 → 接口 → 添加新接口 → 协议选「WireGuard VPN」**
- **状态 → WireGuard**
- 命令行敲 `wg`

配置存在标准的 `/etc/config/network`，没有自造菜单、私有格式或 `wg-quick`。

已在 RAX3000H（OpenWrt 25.12.6 / LuCI master / Cortex-A9 soft-float）实机验证。

> 固件来自 [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt)。
> 本项目是跑在其上的附加组件，非 fork，无代码血缘。

---

## 一、开始之前

适用 **RAX3000H**（中国移动定制 AX3000）+ 上述固件。二进制按 **Cortex-A9 soft-float（无 VFP/NEON）**
静态编译，换平台前先看[第五节](#五为什么需要它)与 `wireguard/build/check-vfp.sh`。

| 需要 | 说明 |
|---|---|
| `/plugins` 剩余 ≥ 2 MB | 二进制 1.3 MB + 注入层 60 KB |
| 设备 SSH | root 密码 |
| 电脑 | Python 3.8+ 与 `paramiko` |
| WireGuard 配置 | 服务商的 `*.conf`，或服务端公钥与端点 |

不需要设备联网、opkg、改固件或重刷。

---

## 二、安装

**1. 下载** [Releases](https://github.com/gtyphoon/openwrt-rax3000h-plugins/releases/latest)
的 `openwrt-rax3000h-plugins-release.zip` 解压，或直接 clone：

```sh
git clone https://github.com/gtyphoon/openwrt-rax3000h-plugins.git
cd openwrt-rax3000h-plugins
```

**2. 装依赖**

```sh
pip install paramiko
```

**3. 一条命令**（IP 和密码换成你的，Windows 上可写 `wireguard\tools\deploy.py`）

```sh
python wireguard/tools/deploy.py --host 192.168.77.1 --password root
```

它会自动完成：缺二进制则推送 → `--version` 做 SIGILL 自检 → 逐文件 md5 校验推送注入层
→ 注册开机钩子并 bind mount → 重启 rpcd / uhttpd / netifd。

看到 `== 结果 ==` 下一排 `ok` 即成功。可重复执行。

> 传输是裸二进制直传 + md5，不依赖设备上的额外工具（这台 BusyBox 没有 `base64`、`openssl`，也没有 sftp-server）。

---

## 三、建隧道

**网络 → 接口 → 添加新接口**，名称 `wg0`，协议选 **WireGuard VPN**。

**最快**：在「常规设置」点 **导入配置**，粘入服务商给的 `*.conf`，
私钥、地址、对端公钥、预共享密钥、端点、AllowedIPs 一次填好。

手填则：

- **常规设置**：私钥、IP 地址（如 `10.0.0.2/32`，有 IPv6 再加一条）、MTU `1420`，监听端口留空
- **对端 Peers**：公钥、预共享密钥、允许的 IP、端点主机与端口、持续保活 `25`
- **防火墙设置**：分配区域（`lan` 或新建 `vpn`），否则不转发

保存并应用。UCI 等价写法：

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

## 四、验证与使用

**看状态**：`wg show wg0`，或浏览器 **状态 → WireGuard**。

**完整自检**（只读，不改配置、不重启接口）：

```sh
python tools/rsh.py -f wireguard/tools/verify.sh
```

覆盖 bind mount、原生路径、开机钩子、`wg` 输出、UAPI 时间戳、rpcd 后端、
源地址绑定的 v4/v6 连通、前端资源与剩余空间，末行给出「N 项通过 / N 项失败」。
接口刚建好时会等待 netifd 就绪并预热握手，不会误报。

> 脚本固定检查 `wg0`。用了别的名字，改 `wireguard/tools/verify.sh` 第 7 行的 `IF=`。

**确认流量走了隧道**：

```sh
ip route get 10.0.0.1              # 应显示 dev wg0
ping -I 10.0.0.2 10.0.0.1          # 绑定隧道源地址
wg show wg0 transfer               # 收发字节对称增长
```

**开机自启**：装完无需再管。`/etc/config` 在持久分区，注入由
`/etc/uci-defaults/zz-wg-luci` 在 netifd 启动前恢复，另有 `@reboot` cron 兜底。

**卸载**：

```sh
python wireguard/tools/uninstall.py                # 停用并删除部署文件
python wireguard/tools/uninstall.py --keep-files   # 只停用，保留文件
```

不动 `/etc/config`，接口、密钥、peer 原样保留，重装即恢复；脚本会比对全部配置文件 MD5 并报告。
设备上也可跑 `sh /plugins/wg/uninstall.sh [--keep-files]`。

**升级**：`deploy.py` 默认只更新脚本与页面；加 `--with-bin` 连二进制一起换（会先停隧道）。

**手动安装**（不用 Python）：把 `bin/` 两个二进制、`files/` 的 `*.sh` 与 `inject/` 整棵树
按原结构放到 `/plugins/wg/`，然后：

```sh
chmod +x /plugins/wg/*.sh /plugins/wg/bin/* /plugins/wg/inject/netifd-proto/wireguard.sh
/plugins/wg/install.sh
```

> **必须用 `scp -O`**。Dropbear 自带 scp 但无 sftp-server，而 OpenSSH 9.0 起默认走 SFTP。
> WinSCP 把协议选成 SCP。

---

## 五、为什么需要它

| 硬约束 | 实测证据 |
|---|---|
| 内核未编 WireGuard | `ip link add wgtest type wireguard` → `RTNETLINK: Not supported` |
| 无 overlayfs | `/proc/filesystems` 无 overlay |
| opkg 装不了包 | 源 404；官方 `arm_cortex-a9` 包是 hard-float，与本机 soft-float ABI 不符 |
| 无 VFP/NEON | `/proc/cpuinfo` Features 无 vfp；含 VFP 指令的二进制一执行就 SIGILL |

所以：**boringtun 负责加密收发**，**官方 LuCI 组件 bind mount 注入只读区**——
不需要 overlayfs，合并区在 tmpfs，不写 flash。

`wireguard-go` 在这里用不了：即使 `GOARM=5`，编出来仍含 453 条 VFP 指令，启动即 SIGILL。

---

## 六、改了什么

改动面刻意压到最小，便于审计与跟随上游。

**上游补丁 2 个**，都是真 bug：

1. **wireguard-tools** — 内核无 wireguard link kind 时，`RTM_GETLINK` 的 kind 过滤被忽略并返回全部网卡，
   于是 `wg` 对每个无关网卡报 `Protocol not supported`，用户态隧道还被打印两遍。
   改为在回包侧复核 `IFLA_INFO_KIND`；顺带支持 UAPI 的 `own_public_key`，让只暴露公钥的实现也能显示接口公钥。
2. **boringtun** — UAPI 的 `last_handshake_time_sec` 应是绝对 Unix 时间戳，它却写「握手距今时长」，
   导致 `wg show` 与 LuCI 显示「57 years ago」。改为换算成绝对时间。

**本地改动件仅 1 个**：`wireguard/files/inject/netifd-proto/wireguard.sh`，基于官方 **openwrt-25.12**，
只有两处不同，文件内以 `USERLAND:` 标注——建链路改调 boringtun、teardown 改停 boringtun。
密钥、`syncconf`、地址、路由、host dependency、renew handler 全部官方原样。

**其余全是上游原样**：两个前端 JS、`menu.json`、`acl.json`、rpcd 的 `luci.wireguard`、`wireguard_watchdog`。

细节与验证记录见 [README-LuCI.md](README-LuCI.md)，许可与分发义务见 [NOTICE.md](../NOTICE.md)。

---

## 七、目录

本模块在仓库的 `wireguard/` 下，其余模块见[仓库根 README](../README.md)。

```
wireguard/
├── bin/            预编译 soft-float 静态二进制（wg / boringtun-cli）
├── patches/        两个上游补丁
├── src/            已打补丁的上游完整源码（GPL 源码随附）+ PROVENANCE.txt
│   ├── wireguard-tools/   1.0.20260223
│   ├── boringtun/         0.7.1
│   └── *.tar.gz           上面两棵树的打包版
├── build/          复现二进制的脚本 + VFP 安全自检
├── files/          注入层
│   ├── ctl.sh            boringtun 进程与 TUN 生命周期
│   ├── wg-boot.sh        bind mount 注入，幂等，支持热更新
│   ├── install.sh        一次性安装
│   ├── uninstall.sh      一键卸载（不动 /etc/config）
│   └── inject/           要落到只读区的官方文件
├── tools/          deploy.py、uninstall.py、verify.sh
├── ref/            官方源码蓝本，便于 diff
└── README*.md      本模块文档
```

仓库根目录的 `tools/rsh.py` 是三个模块共用的设备远程执行助手。

重编译（Linux）：`wireguard/build/build.sh` 直接用 `src/` 的已打补丁源码，无需联网；
产物用 `wireguard/build/check-vfp.sh` 验证不含 VFP 指令。

---

## 八、已知限制

- **性能**：Cortex-A9 纯软件 ChaCha20-Poly1305 单线程，量级 10–30 Mbps，适合远程管理，不适合主力下载
- **没有 `wg-quick`**（官方 OpenWrt 也不装），一切走 netifd + LuCI
- `/etc` 是 tmpfs，持久区只有 `/plugins`、`/etc/config`、`/etc/uci-defaults`、`/etc/crontabs` 等
- **LuCI master 的 Watchdog 勾选框在 25.12 上是空的**——官方 shell proto 就没实现，非本项目引入。
  需要重解析看门狗就加 cron：`echo '* * * * * /usr/bin/wireguard_watchdog' >> /etc/crontabs/root`

---

## 致谢

- [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt) —— 本项目所依附的固件，
  保留原厂内核与驱动，提供 OpenWrt 25 用户态与 LuCI
- [cloudflare/boringtun](https://github.com/cloudflare/boringtun) —— 用户态 WireGuard 实现
- [wireguard-tools](https://git.zx2c4.com/wireguard-tools) —— `wg` 命令行
- [OpenWrt / LuCI](https://github.com/openwrt/luci) —— 前端、rpcd 与 netifd proto 的上游

两处上游 bug 的修改见 `patches/`，欢迎回馈上游。

## 许可证

本项目自身的脚本、注入层、构建工具与文档为 **MIT**（见 `LICENSE`）。

捆绑的第三方组件**各自保留原许可**：wireguard-tools 与 `wg` 为 **GPL-2.0**，
boringtun 为 **BSD-3-Clause**，LuCI 组件与 netifd proto 为 **Apache-2.0**，
`wireguard_watchdog` 为 **GPL-2.0**。完整组件表见 [NOTICE.md](NOTICE.md)。

`src/` 随仓库提供打好补丁的完整上游源码，满足 GPLv2 第 3 条的源码随附要求。

## 免责声明

非官方个人项目，与设备厂商、OpenWrt 官方及上述上游项目均无隶属关系。
修改路由器系统有风险，请自行备份并确认型号，后果自负。