# hwaccel — 海思硬件加速（CFE / LSW PFE）LuCI 驾驶舱

把 RAX3000H 原厂内核自带的硬件转发/加速引擎接入 LuCI：**状态 → 硬件加速**，
并在 **状态 → 概览** 保留「硬件加速」摘要。页面数据全部来自内核原厂驱动的
`/proc/hsan` 与 `/proc/net/dev`，不依赖原厂用户态守护进程，也不构造假数据。

**它不需要“启用”硬件加速——加速驱动本来就在跑。** 原厂内核模块
`hi_kcfe_lrn` / `hi_kcfe_lrn_l4` / `hi_lsw_pfe` / `hi_lsw_dp` 由固件的
`/usr/bin/rax-network wired-modules` 在开机时加载，CFE 学习默认开启
（`/proc/hsan/cfe/lrn/enable = 1`），已转发的连接会进入 PFE 硬件 NAPT 流表。
本模块补的是管理界面这一层。

## 安装

```sh
python hwaccel/deploy.py --host 192.168.77.1 --password root
```

只推送不安装：`python hwaccel/deploy.py --no-install`。
装完在浏览器按 `Ctrl+F5` 刷新，进入 **状态 → 硬件加速**。

## 页面功能

### 实时转发驾驶舱

- **顶部工具条**：刷新时间、加速/老化/引擎状态胶囊、`3s / 5s / 10s` 轮询间隔、暂停与手动刷新
- **KPI 卡片**：WAN 实时吞吐与包速率、硬件 NAPT 包占比（PFE 转发 vs 上送 CPU）、硬件加速流数与加速率、CFE / LSW IPv4 流表水位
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

### ubus 接口

`luci.hwaccel` 提供 `getStatus`（完整状态，兼容概览摘要）、`getMetrics`（不含流表的轻量实时指标）、`getFlows`（流表明细）与 `setConfig` / `flush` / `clearFail`。

## 自检

```sh
python tools/rsh.py -f hwaccel/verify.sh
```

共 62 项，覆盖注入可见性、HTTP 静态资源、`luci.hwaccel` 的 `getStatus` /
`getMetrics` / `getFlows` 与 ACL、`/proc/hsan` 与驱动加载、写通道幂等回写、
开机钩子与合并区、与其它插件共存。

## 卸载

```sh
python tools/rsh.py "sh /plugins/hwaccel/uninstall.sh [--keep-files]"
```

只移除 LuCI 注入与开机钩子，不动 `/etc/config/network`，也不卸载内核模块或改加速状态。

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
