# MaoFan 主题 + 仪表盘（RAX3000H 只读根文件系统适配）

> 仓库 [openwrt-rax3000h-plugins](../README.md) 中的主题模块，另外还有 [WireGuard](../wireguard/README.md) 与 [DDNS](../ddns/README.md)。

把 [huladabang/luci-theme-maofan](https://github.com/huladabang/luci-theme-maofan)（猫点饭）
装到 RAX3000H 上。`inject/` 保持上游原样不改，只解决「装不进去」的问题，并针对海思
平台与只读根文件系统在 `overrides/` 里做少量必要覆盖（存储位置、WiFi 温度、登录壁纸本地缓存）。

已实机验证：OpenWrt 25.12.6 / LuCI master（ucode）/ Cortex-A9 soft-float，
上游版本 **v1.3.6**。

## 为什么不能按官方方法装

官方给的是 `opkg install` 或一键脚本，本机两条路都堵死：

| 障碍 | 实测 |
|---|---|
| 根文件系统只读 | `/dev/ubiblock0_0` squashfs，`/` 使用率 100% |
| 无 overlayfs | `/proc/filesystems` 里没有 overlay |
| 装不了包 | opkg 在，但要写入的 `/www`、`/usr/share`、`/usr/libexec` 全只读 |

所以复用 WireGuard 那套办法：**把官方文件 bind mount 到原生路径**，
合并区放 `/tmp`（tmpfs，不写 flash），注入源放 `/plugins`（jffs2 持久区）。

## 安装

```sh
pip install paramiko
python maofan/deploy.py --host 192.168.77.1 --password root
```

一条命令推送 47 个文件并安装，装完自动切到 MaoFan。浏览器 **Ctrl+F5** 强制刷新即可看到。

自检（只读）：

```sh
python tools/rsh.py -f maofan/verify.sh
```

## 卸载

```sh
python tools/rsh.py "sh /plugins/maofan/uninstall.sh"
python tools/rsh.py "sh /plugins/maofan/uninstall.sh --keep-files"   # 保留文件便于重装
```

恢复 Bootstrap 主题、停采集器、摘开机钩子、拆挂载，并自动复原 WireGuard / DDNS 注入。
`/etc/config/maofan`（主题设置、自定义设备名）默认保留。

只想临时切回原主题，不必卸载：

```sh
uci set luci.main.mediaurlbase='/luci-static/bootstrap'; uci commit luci
```

## 注入了什么

三处「宽目录」bind mount 就覆盖了全部落点：

| 挂载点 | 合并区 | 覆盖内容 |
|---|---|---|
| `/usr/libexec` | `/tmp/.maofan-luci/usrlibexec` | `maofan-run`、`maofan-upgrade.sh`、`rpcd/maofan` |
| `/usr/share` | `/tmp/.maofan-luci/usrshare` | `maofan/*.uc`、`themes/maofan/*.ut`、`menu.d`、`acl.d` |
| `/www/luci-static` | `/tmp/.maofan-luci/wwwstatic` | `maofan/` 静态资源、`resources/maofan/`、`resources/view/maofan/` |

必须挂「宽目录」而不是精确子目录：`maofan/` 这些子目录在只读区**不存在**，
无法凭空创建挂载点，只能把父目录整体合并后覆盖。

另外每次开机复原（`/etc` 是 tmpfs）：

- `/etc/maofan` bind 到 `/plugins/maofan/etc`（每日流量统计与壁纸缓存跨重启保留）
- `/etc/init.d/maofan-collector` + `enable`
- `/etc/config/maofan`（仅首次，不覆盖已有设置）
- `nf_conntrack_acct=1`（未装 nlbwmon 时的单设备速率统计依赖）

## 与 WireGuard / DDNS / 硬件加速共存

四个模块都往只读区注入。挂载宽度：DDNS（`/usr/lib`、`/usr/bin`、`/usr/share`、`/www/luci-static`）> 主题（`/usr/libexec`、`/usr/share`、`/www/luci-static`）> WireGuard（窄目录）> 硬件加速（四个窄目录，最晚叠到最上层）。宽的会盖住窄的，处理办法：

1. 开机钩子按字典序 **`zz-ddns-luci` < `zz-maofan-luci` < `zz-wg-luci` < `zzz-hwaccel-luci`**，**宽的先挂、窄的后挂**
2. `maofan-boot.sh` 每次新挂宽目录后，重跑 `wg-boot.sh` 与 `hwaccel-boot.sh` 让其在新底座上重建；`ddns-boot.sh` 新挂后则重跑 `maofan-boot.sh`、`wg-boot.sh` 与 `hwaccel-boot.sh`
3. 两个 boot 脚本都用 `[ "$dst" -ef "$MERGE/$name" ]` 判断注入是否**真的在生效位置**，
   而不是查 `/proc/mounts`——被盖住或惰性拆除残留时，挂载表里仍有那一行，查表会误判
4. 合并区按**三层叠加**建立，顺序不能反：
   **只读底层原貌 → 当前可见内容 → 自己的注入**。
   底层原貌取自 `mount --bind / /tmp/.ro-root`（非递归，不带子挂载），
   能看到被盖住的 squashfs 原始文件。少了这一层，一旦当前可见树被别的挂载弄残缺，
   复制就会把残缺固化，原始 LuCI 文件永久丢失（实测丢过 87 个，登录直接 404）。
   快路径也会补铺底层，因此残缺的合并区能自愈。

## 本机做了哪些适配

| 项 | 值 | 原因 |
|---|---|---|
| `maofan.main.auto_nat` | `0` | NAT 类型检测要额外的 `maofan-stun` 原生二进制，官方只提供 armv7（hard-float）版，本机无 VFP/NEON |
| `maofan.main.update_check` | `0` | Web 在线升级走 opkg/apk，本机装不了包 |
| 仪表盘「存储」数据源 | `/plugins`（`overrides/usrshare/maofan/snapshot.uc`） | 根是只读 squashfs，ubus 的 `root` 恒报 2560K / 0 可用。`/plugins` 才是唯一可写的持久区，与「状态 → 概览」的「数据空间」一致 |
| 仪表盘 WiFi 温度 | 同一份 `snapshot.uc` | 上游只认 `mwctl/iwpriv stat`（MTK）且只找 `/usr/sbin`、`/sbin`；本机 `iwpriv` 在 `/bin`，海思 Hi5622 用私有 ioctl `iwpriv vap0/vap8 get_temp`。已兼容两种查询并把 2.4G/5G 结果写入标准字段 `temperatures.wifi` / `wifi_details` |
| 登录页 Bing 壁纸 | `overrides/usrshare/maofan/wallpapers.uc`、`overrides/usrshare/ucode/luci/template/themes/maofan/sysauth.ut` | 路由定时把必应 1920×1080（约 300 KB，原 UHD 常 3–4 MB）抓到 `/www/luci-static/maofan/wallpapers-cache/`（tmpfs），登录页从路由本地加载，失败再回退远程 URL；超时从 4 秒放宽到 12 秒，默认显示当天第一张，`Referrer-Policy: no-referrer` 避免外链被拦 |

`inject/` 仍保持上游原样；覆盖文件放 `overrides/usrshare/...`（`usrshare` 对应合并区 `/usr/share`），
`maofan-boot.sh` 每次绑定后把它们覆盖进合并区。`snapshot.uc` 内以 `RAX3000H:` 注释标出新增段。

其余全部保持上游默认，包括 5 秒采样、侧边栏导航。
想要 NAT 检测，需要自行交叉编译 soft-float 版 `maofan-stun` 并把 `auto_nat` 改回 `1`。

## 目录

```
maofan/
├── inject/          上游三包的完整文件树（maofan-data / luci-app-maofan / luci-theme-maofan）
├── overrides/       本机覆盖文件（usrshare/maofan/snapshot.uc、wallpapers.uc、themes/maofan/sysauth.ut）
├── maofan-boot.sh   bind mount 注入 + /etc 复原，幂等
├── install.sh       一次性安装
├── uninstall.sh     一键卸载（恢复 Bootstrap，复原 WireGuard）
├── verify.sh        49 项只读自检（含底层原始文件完整性比对）
└── deploy.py        推送 + 安装
```

## 升级上游版本

下载新版三个 `*_all.ipk`，解开取 `data.tar.gz` 内容替换 `inject/`，再跑 `deploy.py`。
`inject/` 是上游原样文件，不要在里面改东西——本机适配放在 `install.sh` 的 uci 设置
和 `overrides/` 的完整覆盖文件里；升级后若上游 `snapshot.uc`、`wallpapers.uc` 或 `sysauth.ut`
的取数/渲染逻辑变了，按新文件重新合并 `overrides/` 中对应改动即可。

## 许可

`inject/` 内为上游 MaoFan 项目文件，版权归 huladabang，按其原许可分发。
本目录的注入脚本与工具为 MIT。