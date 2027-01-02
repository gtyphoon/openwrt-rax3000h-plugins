# openwrt-rax3000h-plugins

**简体中文** | [English](README.en.md)

给「内核没 WireGuard、根只读 squashfs、无 overlayfs、装不了 opkg/apk 包」的
**RAX3000H**（OpenWrt 25.12.6 / LuCI master / Cortex-A9 soft-float）准备的四个扩展模块。
全部靠 **bind mount 注入只读区**：不刷固件、不用 overlayfs，合并区在 `/tmp`（不写 flash），
注入源与脚本在持久区 `/plugins`，装完用法与原生 OpenWrt 一致。

| 模块 | 装完得到什么 | 说明 |
|---|---|---|
| **WireGuard** | 网络 → 接口选「WireGuard VPN」、状态 → WireGuard、命令行 `wg` | [wireguard/README.md](wireguard/README.md) |
| **MaoFan 主题** | 猫点饭主题 + 仪表盘 | [maofan/README.md](maofan/README.md) |
| **DDNS** | 服务 → 动态 DNS（ddns-scripts 2.8.7 + luci-app-ddns + 中文） | [ddns/README.md](ddns/README.md) |
| **硬件加速** | 状态 → 硬件加速：实时转发驾驶舱（KPI、转发通路、趋势图、流明细）+ 平台健康（CPU 调频、SoC 与 WiFi 2.4G/5G 温度、原厂扩展加速库），可选加载原厂调频/温控/L3/组播/VXLAN/HSLINK 模块 | [hwaccel/README.md](hwaccel/README.md) |

四个模块可以只装一个，也可以同时装。

> 上游固件来源：[Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt)，本仓库不是该固件的 fork。
> 相关固件项目：[gtyphoon/RAX3000H-ImmortalWrt](https://github.com/gtyphoon/RAX3000H-ImmortalWrt) 已在 `plugins/` 中内置本仓库四个插件的同步快照并打包进 rootfs，刷该固件后无需再运行本仓库的部署脚本。本仓库仍用于已有 RAX3000H OpenWrt 系统单独安装/更新插件，或作为插件源码开发仓库；当前同步版本见固件的 [`plugins/README.md`](https://github.com/gtyphoon/RAX3000H-ImmortalWrt/blob/main/plugins/README.md)。

#### 关联项目介绍

[RAX3000H-ImmortalWrt](https://github.com/gtyphoon/RAX3000H-ImmortalWrt) 在四个插件之外还内置了针对这台设备的优化：

- **usteer 漫游与频段引导**：内置 `rax-hostapd-ubus` 兼容层接入原厂 hostapd，支持多 AP 漫游和 2.4G/5G 频段引导
- **5 GHz 无线优化**：CN/HK 国家码、HK DFS 100–144、160 MHz；去掉厂商驱动约 60 秒 CAC 等待，改 SSID/信道后不再久等信号
- **有线 Mesh / 多 AP 漫游**：802.11r / 802.11k / 802.11v，支持一键旁挂（AP / 交换机）模式
- **无线 Mesh / 无线回程（实验性）**：AP+STA 中继与 `wwan` 无线回程（原厂驱动不支持 802.11s / EasyMesh，优先有线）
- **测速与排障工具**：内置 `iperf3`、`tcpdump-mini`、`curl`；支持网页刷写和 A/B 双槽管理
- **CPU 调频与温控**：加载原厂扩展模块后可在硬件加速页切换 CPU 频点（800–1600 MHz，默认 1.2 GHz），并查看 SoC / WiFi 温度（`.ko` 由独立部署脚本或固件安装器自动从原厂备份/rootfs 提取，无需手工准备）

需要这些额外功能，请直接下载完整固件：[RAX3000H-ImmortalWrt Releases](https://github.com/gtyphoon/RAX3000H-ImmortalWrt/releases)。

## 环境要求

| 需要 | 说明 |
|---|---|
| 设备 | RAX3000H + 上述固件 |
| `/plugins` 剩余空间 | WireGuard ~1.4 MB、MaoFan ~0.8 MB、DDNS ~0.2 MB、硬件加速 <0.1 MB（另加自动提取的原厂 `.ko` 约 0.16 MB） |
| 设备 SSH | root 密码（脚本默认 `root/root`） |
| 电脑 | Python 3.8+ 与 `paramiko` |

不需要设备联网。

## 安装

下载 [Releases](https://github.com/gtyphoon/openwrt-rax3000h-plugins/releases/latest)
的 `openwrt-rax3000h-plugins-release.zip` 解压，或直接 clone：

```sh
git clone https://github.com/gtyphoon/openwrt-rax3000h-plugins.git
cd openwrt-rax3000h-plugins
pip install paramiko
```

按需执行（IP、密码换成你的；都可重复执行）：

```sh
python wireguard/tools/deploy.py --host 192.168.77.1 --password root   # WireGuard
python maofan/deploy.py          --host 192.168.77.1 --password root   # MaoFan 主题
python ddns/deploy.py            --host 192.168.77.1 --password root   # DDNS
python hwaccel/deploy.py         --host 192.168.77.1 --password root   # 硬件加速
```

硬件加速的 CPU 调频/温控/L3/组播/VXLAN/HSLINK 扩展需要 12 个原厂 `.ko`
（仓库与 Release 不随附，见 `NOTICE.md`）。部署时若 `hwaccel/vendor-ko/` 缺少模块，
`deploy.py` 会自动从仓库同级的 `rax3000h-flasher/backup/mtd13-rootfsa.bin` 提取到
`hwaccel/vendor-ko/` 再推送到设备；也可单独运行
`python hwaccel/extract_vendor_ko.py [--from 备份路径]`。刷入已内置本插件的新版
RAX3000H-ImmortalWrt 固件时，安装器会自动从设备原厂 rootfs 提取这些模块并补齐到
`/plugins/hwaccel/ko`，无需再手工部署。
完整的提取、部署与排障步骤见 [原厂扩展模块（`.ko`）提取说明](docs/vendor-ko.md)，模块加载细节见 [hwaccel/README.md](hwaccel/README.md)。

装完刷新 LuCI（Ctrl+F5）即见对应菜单。各模块的配置与用法见自己的 README。

## 自检（只读）

```sh
python tools/rsh.py -f wireguard/tools/verify.sh   # WireGuard 27 项
python tools/rsh.py -f maofan/verify.sh            # MaoFan 49 项
python tools/rsh.py "sh /plugins/ddns/verify.sh"   # DDNS 53 项
python tools/rsh.py -f hwaccel/verify.sh           # 硬件加速 105 项
```

`tools/rsh.py` 是各模块共用的设备远程执行助手，用法 `python tools/rsh.py "命令"` 或 `-f 脚本`。

## 卸载

默认都保留 `/etc/config/` 下的配置（接口、主题设置、DDNS 规则），重装即恢复；
卸载任一模块会自动复原其它模块的注入。硬件加速的卸载只移除 LuCI 页面与注入
（及扩展模块的开机加载），不改 `/etc/config/network`，也不改加速开关；已加载的扩展模块
与运行时调优在本次运行期间保留，重启后自然消失。

```sh
python wireguard/tools/uninstall.py [--keep-files]
python tools/rsh.py "sh /plugins/maofan/uninstall.sh [--keep-files]"
python tools/rsh.py "sh /plugins/ddns/uninstall.sh [--keep-files]"
python tools/rsh.py "sh /plugins/hwaccel/uninstall.sh [--keep-files]"
```

## 四个模块如何共存

都往只读区注入，且挂载宽度不同：DDNS（`/usr/lib`、`/usr/bin`、`/usr/share`、`/www/luci-static`）
> MaoFan（`/usr/libexec`、`/usr/share`、`/www/luci-static`）> WireGuard（`menu.d`、`rpcd`、`resources/*` 等窄目录）
> 硬件加速（`menu.d`、`rpcd`、`resources/*` 四个窄目录，最晚叠到最上层）。宽的会盖住窄的，所以：

1. 开机钩子按字典序 `zz-ddns-luci` < `zz-maofan-luci` < `zz-wg-luci` < `zzz-hwaccel-luci`，**宽的先挂、窄的后挂**
2. 每个 boot 脚本新挂完自己的目录后，按宽→窄重跑其它模块的 boot 脚本
3. 合并区三层叠加：只读底层原貌（`/tmp/.ro-root`）→ 当前可见 → 自己的注入；判活用 `-ef` 而非查挂载表
4. `/etc` 是 tmpfs，init 脚本、hotplug 脚本与配置由 `zz-*` 钩子和 crontab `@reboot` 每次开机复原

## 目录

```
wireguard/   WireGuard：预编译二进制、已打补丁源码、注入层、部署工具
maofan/      MaoFan 主题 + 仪表盘注入
ddns/        DDNS（ddns-scripts + luci-app-ddns + resolveip）
hwaccel/     海思 CFE / LSW PFE 硬件加速驾驶舱与原厂扩展加载（.ko 不随仓库）
tools/       rsh.py —— 共用远程执行助手
NOTICE.md    第三方组件与许可证
LICENSE      MIT（本项目自身脚本与文档）
```

## 许可证

本项目自身的脚本、注入层、构建工具与文档为 **MIT**（见 [LICENSE](LICENSE)）。
捆绑的第三方组件各自保留原许可（GPL-2.0 / BSD-3-Clause / Apache-2.0 等），完整清单见 [NOTICE.md](NOTICE.md)。

## 免责声明

非官方个人项目，与设备厂商、OpenWrt 官方及上游项目均无隶属关系。
修改路由器系统有风险，请自行备份并确认型号，后果自负。
