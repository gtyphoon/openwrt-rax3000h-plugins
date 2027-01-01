# DDNS 动态域名（RAX3000H 只读根文件系统适配）

> 仓库 [openwrt-rax3000h-plugins](../README.md) 中的 DDNS 模块，另外还有 [WireGuard](../wireguard/README.md) 与 [MaoFan 主题](../maofan/README.md)。

把 OpenWrt 25.12.6 官方的 DDNS 套件装到 RAX3000H 上。**上游原样，不改一行代码**，
只解决「装不进去」的问题，装完与原生 OpenWrt 的用法完全一致。

| 组件 | 版本 | 来源 |
|---|---|---|
| ddns-scripts | 2.8.7-3 | `packages/arm_cortex-a9/packages/` |
| ddns-scripts-services | 2.8.7-3 | 同上 |
| luci-app-ddns | 26.363 | `packages/arm_cortex-a9/luci/` |
| luci-i18n-ddns-zh-cn | 26.363 | 同上 |
| resolveip | 2 | `packages/arm_cortex-a9/base/`（ddns-scripts 依赖里缺它） |

已实机验证：OpenWrt 25.12.6 / Cortex-A9 soft-float / 根只读 squashfs。

## 为什么不能按官方方法装

| 障碍 | 实测 |
|---|---|
| 根文件系统只读 | `/dev/ubiblock0_0` squashfs，无 overlayfs，写入 `/usr`、`/www` 全失败 |
| 官方源换了包格式 | 25.12 起是 **apk v3（ADB）**，`Packages.gz` 404，opkg 根本读不到索引 |
| 依赖缺失 | ddns-scripts 依赖 `resolveip`，固件里没有，`nslookup` 顶不上 |

所以沿用 WireGuard / MaoFan 那套办法：**把官方文件 bind mount 到原生路径**，
合并区放 `/tmp`（tmpfs，不写 flash），注入源放 `/plugins/ddns`（jffs2 持久区）。

## 安装

```sh
pip install paramiko
python ddns/deploy.py --host 192.168.77.1 --password root
```

一条命令推送全部文件并安装，装完在 LuCI「服务 → 动态 DNS」里配置，浏览器 **Ctrl+F5**。
自检（只读）：

```sh
python tools/rsh.py "sh /plugins/ddns/verify.sh"      # 53 项
```

## 卸载

```sh
python tools/rsh.py "sh /plugins/ddns/uninstall.sh"
python tools/rsh.py "sh /plugins/ddns/uninstall.sh --keep-files"   # 保留文件便于重装
```

停服务、摘开机钩子、逐层拆净挂载，并自动复原 MaoFan 与 WireGuard 的注入。
`/etc/config/ddns`（账号与规则）默认保留。

## 注入了什么

四个「宽目录」bind mount 覆盖全部落点：

| 挂载点 | 合并区 | 覆盖内容 |
|---|---|---|
| `/usr/lib` | `/tmp/.ddns-luci/usrlib` | `ddns/*.sh`、`lua/luci/i18n/ddns.zh-cn.lmo` |
| `/usr/bin` | `/tmp/.ddns-luci/usrbin` | `ddns`、`resolveip` |
| `/usr/share` | `/tmp/.ddns-luci/usrshare` | `ddns/{version,default/*.json 67 个}`、`luci/menu.d`、`rpcd/{acl.d,ucode}` |
| `/www/luci-static` | `/tmp/.ddns-luci/wwwstatic` | `view/ddns/overview.js`、`view/status/include/70_ddns.js` |

另外每次开机复原（`/etc` 是 tmpfs）：

- `/etc/init.d/ddns` + `enable`（procd 托管，hotplug 触发用）
- `/etc/hotplug.d/iface/95-ddns`
- `/etc/config/ddns`（仅首次，不覆盖已有设置）
- `/etc/uci-defaults/zz-ddns-luci` 开机钩子 + crontab `@reboot` 兜底

## 与 WireGuard / MaoFan / 硬件加速共存

1. 开机钩子命名 `zz-ddns-luci`，字典序早于 `zz-maofan-luci`、`zz-wg-luci`、`zzz-hwaccel-luci`：
   **最宽的先挂、最窄的最后挂**
2. `ddns-boot.sh` 每次新挂后重跑 `maofan-boot.sh`、`wg-boot.sh`、`hwaccel-boot.sh`，让它们的窄挂载重新叠上来
3. 合并区同样按**三层叠加**：只读底层原貌（`/tmp/.ro-root`）→ 当前可见 → 自己的注入
4. 判活用 `[ "$dst" -ef "$MERGE/$name" ]`，比 `/proc/mounts` 可靠

## 本机与原生 OpenWrt 的差异

| 项 | 情况 |
|---|---|
| 传输工具 | 无 `curl`/`openssl`；ddns-scripts 2.8.7 已改用 `wget`（本地是 `uclient-fetch`，支持 HTTPS），内置 67 个 JSON 服务商正常可用 |
| 扩展服务商 | `ddns-scripts-cloudflare` 等独立包要 `curl`，未装；需要时得再注入 curl 及依赖 |
| `ip_source=interface` | 不可用：依赖 `ip -o -br -js`，本机 busybox `ip` 不支持；用默认的 `network`（ubus）即可 |
| `dns_server` | 建议留空；设了会走 `verify_host_port`（`resolveip` + `nc`，两个都有） |
| 上游已知 bug | `dynamic_dns_updater.sh` 第 267 行调用不存在的 `stop_section_processes`（[openwrt/packages#30377](https://github.com/openwrt/packages/issues/30377)），启动时会打一行 `not found` 然后正常继续；官方 25.12.6 同样如此，未打补丁 |

已做的功能验证：临时 custom 规则（`ip_source=web` 从本机取 IP、`update_url` 指向本机），
日志走到 `Current IP detected` → `Update needed` → `Provider answered: good ...` → `Update successful`。

## 目录

```
ddns/
├── inject/          官方 5 个包的完整文件树（83 个文件，原样）
├── ddns-boot.sh     bind mount 注入 + /etc 复原，幂等
├── install.sh       一次性安装
├── uninstall.sh     一键卸载（逐层拆净，复原 MaoFan / WireGuard）
├── verify.sh        53 项只读自检
└── deploy.py        推送 + 安装
```

## 升级上游版本

装 `apk-tools` 或用 [7Ji/adumpk](https://github.com/7Ji/adumpk) 解开新的 `.apk`，
把 data 部分解包覆盖到 `inject/`（保持 `inject/` 内为上游原样），再跑 `deploy.py`。

## 许可

`inject/` 内为上游 OpenWrt 官方包文件，按其原许可（GPL-2.0 / Apache-2.0）分发。
本目录的注入脚本与工具为 MIT。
