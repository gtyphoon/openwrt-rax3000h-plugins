# hwaccel — 海思硬件加速（CFE / LSW PFE）LuCI 驾驶舱

把 RAX3000H 原厂内核自带的硬件转发/加速引擎接入 LuCI：**状态 → 硬件加速**，
并在 **状态 → 概览** 保留「硬件加速」摘要。页面数据全部来自内核原厂驱动的
`/proc/hsan`、`/proc/net/dev` 与 `/sys`，不依赖原厂用户态守护进程，也不构造假数据。

**它不需要“启用”硬件加速——加速驱动本来就在跑。** 原厂内核模块
`hi_kcfe_lrn` / `hi_kcfe_lrn_l4` / `hi_lsw_pfe` / `hi_lsw_dp` 由固件的
`/usr/bin/rax-network wired-modules` 在开机时加载，CFE 学习默认开启
（`/proc/hsan/cfe/lrn/enable = 1`），已转发的连接会进入 PFE 硬件 NAPT 流表。
本模块补的是管理界面这一层，并可额外加载原厂自带的调频/温控/扩展加速模块。

## 安装

```sh
python hwaccel/deploy.py --host 192.168.77.1 --password root
```

只推送不安装：`python hwaccel/deploy.py --no-install`。
装完在浏览器按 `Ctrl+F5` 刷新，进入 **状态 → 硬件加速**。

### 原厂扩展模块（CPU 调频 / 温控 / L3 / 组播 / VXLAN / HSLINK）

这 12 个 `.ko` 的版权归设备厂商所有，**本仓库与 Release 不随附**（见 `NOTICE.md`）。
可任选一种方式提供：

**方式 A：直接指定已有原厂文件路径（无需复制）**

```sh
# 指向已经解包的原厂 rootfs 或含 .ko 的目录即可，deploy.py 会递归查找并推送
python hwaccel/deploy.py --host 192.168.77.1 --password root --ko-dir /path/to/original-rootfs/lib
# 或指向本机已有的原厂模块目录（如 原厂固件分析/modules）
python hwaccel/deploy.py --host 192.168.77.1 --password root --ko-dir ../原厂固件分析/modules
```

`deploy.py` 不传 `--ko-dir` 时也会自动搜索 `hwaccel/vendor-ko/`、`HWACCEL_KO_DIR`、
`../../原厂固件分析/modules/`；缺失时再自动尝试方式 B 提取。`--no-extract-ko` 可关闭自动提取。

**方式 B：从原厂固件备份自动提取到 `hwaccel/vendor-ko/`**

```sh
python hwaccel/extract_vendor_ko.py
# 或明确指定来源（可重复；支持 rootfs 目录、tar.gz、squashfs、mtd13-rootfsa.bin、备份目录）
python hwaccel/extract_vendor_ko.py --from /path/to/mtd13-rootfsa.bin
```

- 不传 `--from` 时自动查找仓库同级的 `rax3000h-flasher/backup/mtd13-rootfsa.bin`、
  `原厂固件分析/extracted/rootfsa.squashfs`、`rootfsa-rootfs.tar.gz`、`原厂固件分析/modules/`；
- 只从你自己的原厂固件中提取这 12 个文件，输出到 `hwaccel/vendor-ko/`（已加入 `.gitignore`）；
- UBI 分区备份在脚本内解析出 SquashFS，再调用 `unsquashfs` 只取这 12 个文件；
  Linux 需装 `squashfs-tools`，Windows 自动调用 WSL 里的 `unsquashfs`；
  直接给已解包目录或 `rootfsa-rootfs.tar.gz` 则不需要 `unsquashfs`。

需要的 12 个文件（原厂位置：`/lib/hisilicon/ko/` 与 `/lib/modules/5.10.0/`）：
`hi_efuse.ko` `hi_kpmupwm.ko` `pwm-regulator.ko` `hi_clk_corrector.ko` `hi_cpufreq.ko`
`hi_kcfe_lrn_l3.ko` `hi_kcfe_lrn_mc.ko` `hi_kcfe_mc_list.ko` `hi_kcfe_lrn_vxlan.ko` `hi_khslink.ko`
`hi_knet_cdev.ko` `hi_tvsensor.ko`。

> 当前 OpenWrt rootfs（`/lib/hisilicon/ko` 仅 18 个基础模块、`/lib/modules/5.10.0` 仅 2 个）
> **不包含**这 12 个扩展模块，因此不能在路由器上直接 `insmod` 系统自带路径；
> 需要由电脑侧推送并保存在设备持久区 `/plugins/hwaccel/ko/`（约 160 KB）。

`deploy.py` 找到的模块推送到设备 `/plugins/hwaccel/ko/`，
**不会写进仓库**。缺少模块时仍会安装基础页面与实时驾驶舱，
只是调频/温控/扩展能力显示“未加载”。

开机加载由 `vendor-extra.sh` 完成：`hwaccel-boot.sh` 异步启动它（等待基础转发模块最多
60 秒，避免开机顺序竞态），`@reboot` cron 兜底；脚本幂等、带互斥锁，已加载模块直接跳过。
模块按原厂 `luofu` 依赖顺序加载：

| 能力 | 模块 | 设备接口 |
|---|---|---|
| CPU 调频 | `hi_efuse` `hi_kpmupwm` `pwm-regulator` `hi_clk_corrector` `hi_cpufreq` | `/sys/devices/system/cpu/cpu0/cpufreq`（800/1000/1200/1400/1600 MHz） |
| CFE L3 学习 | `hi_kcfe_lrn_l3` | `/proc/hsan/cfe/l3` |
| 组播学习 | `hi_kcfe_lrn_mc` `hi_kcfe_mc_list` | `/proc/hsan/cfe/mc` |
| VXLAN | `hi_kcfe_lrn_vxlan` | `/proc/hsan/cfe/vxlan`、`/proc/hsan/cfe/table/vxlan_tnl` |
| HSLINK 邻居联动 | `hi_khslink` | `/proc/hsan/cfe/hslink` |
| SoC 温控 | `hi_knet_cdev` `hi_tvsensor` | `/sys/class/thermal/thermal_zone0`、`cooling_device0` |

- CPU 默认沿用原厂 **1.2 GHz**；可在控制中心切换频点，选择写入
  `/plugins/hwaccel/cpu_freq`，开机由 `vendor-extra.sh` 恢复。
- 温控：被动降频阈值 115 °C、临界 125 °C，冷却设备 `net-flow-car`（0/4）。
- 网络调优（写入运行时 sysctl，不改任何配置文件）：
  `nf_conntrack_max=61000`、`nf_conntrack_checksum=0`、`nf_conntrack_udp_timeout=180`、
  `nf_conntrack_tcp_timeout_established=86400`、`rmem_max/wmem_max=1048576`，
  以及原厂 `hsan_boot` 的 LSW 队列调度 `port=4 pri=0..3 weight=10`
  （`queue/buffer` 保留当前更大的值，不覆盖）。

## 页面功能

### 实时转发驾驶舱

- **顶部工具条**：刷新时间、加速/老化/引擎状态胶囊、`3s / 5s / 10s` 轮询间隔、暂停与手动刷新
- **KPI 卡片**：WAN 实时吞吐与包速率、硬件 NAPT 包占比（PFE 转发 vs 上送 CPU）、硬件加速流数与加速率、CFE / LSW IPv4 流表水位
- **平台健康与原厂扩展**：SoC 温度（正常/偏热/过热）、温控阈值与冷却设备状态；CPU 当前频率/策略/可选频点与在线切换；已注册的 5 个 CFE 加速库；L3 / 组播 / VXLAN / HSLINK 在线胶囊
- **实时转发通路**：SVG 拓扑呈现 WAN、LAN 有线、Wi-Fi、LSW PFE、CFE 学习流表、CPU 控制面与 WireGuard wg0；点击任意节点高亮相关链路
- **实时趋势**：60 点环形采样，可在「吞吐 / 包速率 / NAPT 占比」间切换，仅在有新采样时重绘
- **接口实时速率**：按 `/proc/net/dev` 前后两次采样差计算各接口双向 Mbps、RX/TX pps 与丢包
- **加速引擎与流表**：4 个内核模块状态，以及条目水位、学习阈值、NAPT 命中、下发失败等
- **控制中心**：启用硬件加速、启用流表老化、修改学习包数阈值（1–65535）、清空加速流表、清零失败计数
- **未加速原因统计**：14 项 `acc_fail_dump` 计数，零值弱化、非零高亮（SYN/RST/FIN 属握手控制包，不加速是正常设计）
- **硬件流明细**：按「全部 / 硬件加速 / 未加速」、协议、排序（包速率 / 包数 / 硬件优先）筛选，并可按 IP、端口、`flow_id` 搜索；单流包速率由相邻两次采样差计算，最多展示 300 条

页面为单文件 LuCI 视图（`hwaccel/status.js`），支持浅/深色主题与移动端布局；
标签页切到后台时暂停轮询，回到前台立即刷新。

### 数据来源

| 接口 | 含义 |
|---|---|
| `/proc/net/dev` | 各接口收发字节/包/丢包计数（两次采样差算实时速率） |
| `/proc/hsan/net/pie/cnt` | PIE 收包/转发/未匹配/丢弃统计（拓扑汇总） |
| `/etc/config/network` | 只读解析 WAN/LAN 对应的设备名 |
| `/proc/hsan/cfe/lrn/enable` | 学习加速总开关（0/1，默认 1）；写入立即生效 |
| `/proc/hsan/cfe/lrn/age_en` | 流表老化开关（0/1，默认 1） |
| `/proc/hsan/cfe/l4/lrn_pkt_num` | 新建连接经过多少包后下发硬件（默认 5） |
| `/proc/hsan/cfe/lrn/lrn_num` | 内核学习参数（仅展示） |
| `/proc/hsan/cfe/lrn/lrn_flush` | 写入任意值清空硬件加速流表（连接不断，短暂回软件转发并重新学习） |
| `/proc/hsan/cfe/l4/acc_fail_dump` / `acc_fail_clr` | 未进入硬件加速的原因计数 / 清零 |
| `/proc/hsan/cfe/table/flow` | CFE 学习流表（`hw_acc` / `no_acc`、五元组、包数、flow_id） |
| `/proc/hsan/lsw/pfe/cnt` | PFE 转发/NAPT 计数（`ifc_napt`、`rx_napt`、`up_match`、`up_tocpu` 等） |
| `/proc/hsan/lsw/table/ipv4_flow` | LSW 硬件 IPv4 流表占用/峰值 |
| `/proc/hsan/cfe/lrn/dump_lib` | 已注册的 CFE 加速库列表（`l3_ipv4`、`l4_tcp`、`l4_udp`、`vxlan_flow`、`mc_udp`） |
| `/proc/hsan/cfe/l3` `/mc` `/vxlan` `/hslink`、`/proc/hsan/cfe/table/vxlan_tnl` | 原厂扩展学习/隧道/邻居联动状态（仅展示） |
| `/sys/devices/system/cpu/cpu0/cpufreq` | CPU 频率、策略、可用频点（可写 `scaling_setspeed`） |
| `/sys/class/thermal/thermal_zone0`、`cooling_device0` | SoC 温度、阈值与降频冷却设备（只读） |

### ubus 接口

`luci.hwaccel` 提供 `getStatus`（完整状态，兼容概览摘要）、`getMetrics`（不含流表的轻量实时指标）、`getFlows`（流表明细）、`setConfig` / `flush` / `clearFail`，以及 `setCpu`（`freq_khz` 切换 CPU 频点）。

## 自检

```sh
python tools/rsh.py -f hwaccel/verify.sh
```

共 101 项，覆盖注入可见性、HTTP 静态资源、`luci.hwaccel` 的 `getStatus` /
`getMetrics` / `getFlows` / `setCpu` 与 ACL、`/proc/hsan` 与 4 个基础驱动、
12 个原厂扩展模块、cpufreq/thermal/CFE 库与扩展接口、原厂 sysctl 调优、
写通道幂等回写、开机钩子与 `ko/`、与其它插件共存。

## 卸载

```sh
python tools/rsh.py "sh /plugins/hwaccel/uninstall.sh [--keep-files]"
```

只移除 LuCI 注入与开机钩子，不动 `/etc/config/network`，也不改原厂加速开关；
卸载后不再加载原厂扩展模块，已加载的模块与运行时 sysctl 在本次运行期间保留，
重启后自然消失。默认保留 `/etc/config/` 配置，`--keep-files` 额外保留 `/plugins/hwaccel`。

## 注入方式

与 WireGuard / MaoFan / DDNS 相同的 bind mount 注入（根只读无 overlay）：

| 目标 | 注入文件 |
|---|---|
| `/usr/share/luci/menu.d` | `luci-app-hwaccel.json` |
| `/www/luci-static/resources/view` | `hwaccel/status.js`、`status/include/75_hwaccel.js` |
| `/usr/share/rpcd/ucode` | `luci.hwaccel`（rpcd 后端，object `luci.hwaccel`） |
| `/usr/share/rpcd/acl.d` | `luci-app-hwaccel.json` |

开机钩子 `zzz-hwaccel-luci` 排在 `zz-ddns-luci` / `zz-maofan-luci` / `zz-wg-luci`
之后，窄目录叠在最上层；合并区在 `/tmp/.hwaccel-luci`（tmpfs），注入源在
`/plugins/hwaccel/`（持久区）。
