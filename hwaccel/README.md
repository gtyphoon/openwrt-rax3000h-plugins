# hwaccel — 海思硬件加速（CFE / LSW PFE）LuCI 页面

把 RAX3000H 原厂内核自带的硬件转发/加速引擎接入 LuCI：状态 → 硬件加速，
并在 状态 → 概览 增加「硬件加速」摘要。

**它不需要“启用”硬件加速——加速驱动本来就在跑。** 原厂内核模块
`hi_kcfe_lrn` / `hi_kcfe_lrn_l4` / `hi_lsw_pfe` / `hi_lsw_dp` 由固件的
`/usr/bin/rax-network wired-modules` 在开机时加载，CFE 学习默认开启
（`/proc/hsan/cfe/lrn/enable = 1`），已转发的连接会进入 PFE 硬件 NAPT 流表
（`/proc/hsan/cfe/table/flow` 中 `status=hw_acc`，`/proc/hsan/lsw/pfe/cnt`
的 `ifc_napt` 计数持续增长），完全不依赖原厂用户态程序（AndLink 那套）。
缺的只是管理界面，本模块补上这一层。

## 安装

```sh
python hwaccel/deploy.py --host 192.168.77.1 --password root
```

只推送：`python hwaccel/deploy.py --no-install`。
装完浏览器 Ctrl+F5 刷新，进入 **状态 → 硬件加速**。

## 页面功能

数据来源全部是内核原厂驱动的 `/proc/hsan` 接口（不经任何原厂守护进程）：

| 接口 | 含义 |
|---|---|
| `/proc/hsan/cfe/lrn/enable` | 学习加速总开关（0/1，默认 1）；写入立即生效 |
| `/proc/hsan/cfe/lrn/age_en` | 流表老化开关（0/1，默认 1） |
| `/proc/hsan/cfe/l4/lrn_pkt_num` | 新建连接经过多少包后下发硬件（默认 5） |
| `/proc/hsan/cfe/lrn/lrn_num` | 内核学习参数（仅展示） |
| `/proc/hsan/cfe/lrn/lrn_flush` | 写入任意值清空硬件加速流表（连接不断，短暂回软件转发并重新学习） |
| `/proc/hsan/cfe/l4/acc_fail_dump` / `acc_fail_clr` | 未进入硬件加速的原因计数 / 清零 |
| `/proc/hsan/cfe/table/flow` | CFE 学习流表（`hw_acc` / `no_acc`、五元组、包数、flow_id） |
| `/proc/hsan/lsw/pfe/cnt` | PFE 转发/NAPT 计数（`ifc_napt`、`rx_napt`、`up_match`、`up_tocpu` 等） |
| `/proc/hsan/lsw/table/ipv4_flow` | LSW 硬件 IPv4 流表占用/峰值 |

页面提供：

- 开关：启用硬件加速、启用流表老化、修改学习包数阈值
- 操作：清空硬件加速流表、清零失败计数、手动刷新（另有 5 秒自动轮询）
- 运行状态：内核模块、加速流/未加速流条数、CFE/LSW 表占用、PFE NAPT 命中计数
- 未加速原因统计（SYN/RST/FIN 属握手控制包，不进硬件加速是正常设计，不是故障）
- 硬件加速流明细表（最多显示前 300 条）

## 自检

```sh
python tools/rsh.py -f hwaccel/verify.sh
```

覆盖注入可见性、HTTP 静态资源、`luci.hwaccel` ubus 方法与 `getStatus` 字段、
`/proc/hsan` 接口与驱动加载、写通道幂等回写、开机钩子与合并区、与其它插件共存。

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
