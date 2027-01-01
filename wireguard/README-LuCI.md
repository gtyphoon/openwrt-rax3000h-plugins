# 技术细节与实机验证

设备：RAX3000H，`OpenWrt 25.12.6 r33311-981c978eff`，kernel 5.10，
LuCI **master**（`ubus call luci getVersion` → `26.288.56989~75a306d`），
Cortex-A9 **soft-float，无 VFP/NEON**，根为只读 squashfs，**无 overlayfs**。

---

## 一、为什么能做成原生界面

`luci-proto-wireguard` 拆开是四类部件，**只有 netifd 那个脚本会碰内核**：

| 部件 | 路径 | 碰内核 |
|---|---|---|
| 协议注册 + 表单 + peer 表 | `/www/luci-static/resources/protocol/wireguard.js` | 否 |
| 状态页 | `/www/luci-static/resources/view/wireguard/status.js` | 否 |
| 密钥 / 状态 RPC | `/usr/share/rpcd/ucode/luci.wireguard` | 否，只调 `wg` |
| 菜单 + 权限 | `menu.d/*.json`、`acl.d/*.json` | 否 |
| **接口协议处理** | `/lib/netifd/proto/wireguard.sh` | **是** |

官方版里那句 `ip link add dev X type wireguard` 在本机必失败。
**把它换成「确保 boringtun 已建好 TUN」，其余全部原样可用。**

取源码前先定分支：本机 LuCI 是 master 不是 23.05，依赖实测齐全
（`uqr.js`、`tools/widgets.js`、`validation.js`、`ui.Table`、`icons/wireguard.svg`、`luci.getUnixtime`），
所以**前端两个 JS 一行未改**。netifd proto 则取 **25.12**，与设备固件同版本。

---

## 二、两个上游 bug（已修，补丁在 `wireguard/patches/`）

### 1. wireguard-tools：无关网卡噪声 + 隧道重复打印

`kernel_get_wireguard_interfaces()` 发 `RTM_GETLINK` dump 时带了
`IFLA_LINKINFO/IFLA_INFO_KIND = "wireguard"` 过滤。**这个过滤只是提示**：
内核若没有 wireguard 的 rtnl link ops，会**忽略未知 kind 并返回全部链路**。
而 `parse_infomsg()` 只取 `IFLA_IFNAME`，不复核 kind，于是：

- `wg` 逐个探测 lo / eth0 / br-lan…，每个都报 `Unable to access interface X: Protocol not supported`
- `wg0` 是 TUN 设备，也在这份全量回复里；它同时又被 `/var/run/wireguard/*.sock` 枚举到，
  于是**打印两遍**

修法：在回包侧解析 `IFLA_LINKINFO` 并复核 `IFLA_INFO_KIND == "wireguard"`。
正常内核上是恒等操作，无 wireguard 的内核上正确返回空集。

顺带：boringtun 的 UAPI 只输出 `own_public_key`，而 wireguard-tools 只认 `private_key`，
导致接口公钥恒为 `(none)`。补上对 `own_public_key` 的识别（`private_key` 若存在则优先），
不必让用户态实现暴露私钥。

### 2. boringtun：握手时间语义错误

`api_get()` 把 `time_since_last_handshake()` 的返回值直接写进 `last_handshake_time_sec`。
但那个函数返回的是

```rust
duration_since_tun_start - timers[TimeSessionEstablished]   // = now - 会话建立时刻
```

即**握手距今的时长（age）**，而 UAPI 规定该字段是**自 Unix epoch 起的绝对时间戳**。
于是 `wg show` 和 LuCI 都显示「57 years ago」。

修法：`SystemTime::now().checked_sub(age)` 换算成绝对时间。
由 age（单调量）在读取时换算，**时钟跳变后依然正确**，与内核模块行为一致。

> 弯路记录：最初误判为「开机时 NTP 未同步留下的陈旧值，等 rekey 会自愈」，
> 等 100 秒无效；又误判为「进程启动以来的秒数」，在 rpcd 侧写了个换算，
> 那个公式实际约等于「进程启动时刻」，会恒定显示「几秒前」，**把掉线也掩盖掉**。
> 正确判据：在系统时钟已正确时强制新建会话，若时间戳仍是个位数，即为语义问题而非陈旧值。
> 根因修好后，rpcd 的换算已撤销，改回官方原样。

---

## 三、本地改动件（只剩 1 个）

`wireguard/files/inject/netifd-proto/wireguard.sh`，基于官方 25.12，两处 `USERLAND:` 标注：

- 建链路：`ip link add ... type wireguard` → `ctl.sh ensure <iface>`
- teardown：`ip link del` → `ctl.sh stop <iface>`

其余全部官方逻辑，包括 25.12 新增的 `renew_handler=1`、`peer_detect=1`、
`wg syncconf`（保留既有会话）、私钥为空时自动生成、`proto_wireguard_renew()`。

`rpcd/ucode/luci.wireguard`、两个 JS、menu.json、acl.json、`wireguard_watchdog`
**均为官方原样，未改一字**。

---

## 四、文件布放与命名：与原生的一致性

### 生效路径逐字一致

| 原生路径 | 来源包 | 本机 |
|---|---|---|
| `/usr/bin/wg` | wireguard-tools | ✅ |
| `/usr/bin/wireguard_watchdog` | wireguard-tools | ✅ |
| `/lib/netifd/proto/wireguard.sh` | wireguard-tools | ✅（唯一改动件） |
| `/www/luci-static/resources/protocol/wireguard.js` | luci-proto-wireguard | ✅ 原样 |
| `/www/luci-static/resources/view/wireguard/status.js` | luci-proto-wireguard | ✅ 原样 |
| `/usr/share/luci/menu.d/luci-proto-wireguard.json` | luci-proto-wireguard | ✅ 原样 |
| `/usr/share/rpcd/acl.d/luci-wireguard.json` | luci-proto-wireguard | ✅ 原样 |
| `/usr/share/rpcd/ucode/luci.wireguard` | luci-proto-wireguard | ✅ 原样 |

UCI 与运行时命名同样一致：`network.<iface>.proto='wireguard'` + `wireguard_<iface>` peer 段，
控制套接字 `/var/run/wireguard/<iface>.sock`。原生不装 `wg-quick`，本机也没有。

### 存放层无法消除

`/plugins/wg/` 这一层原生没有：本机没有 opkg 也没有 overlayfs，
只能「持久区存一份 + 开机 bind 回真实路径」。
`ctl.sh` / `wg-boot.sh` / `install.sh` 是这个注入器，属于必要增量。

---

## 五、开机自动恢复

`/etc` 是 tmpfs，重启即空；`/www`、`/usr/share`、`/lib/netifd` 在只读 squashfs 上。
持久分区只有 `/plugins`、`/etc/config`、`/etc/dropbear`、`/etc/uci-defaults`、`/etc/crontabs`。

钩子放 **`/etc/uci-defaults/zz-wg-luci`**，由 `/etc/init.d/boot` 在 `START=10` 执行，
**早于 `S20network`**，netifd 启动时就能扫到 proto handler。

关键技巧：`boot` 的 `uci_apply_defaults()` 是

```sh
( . "./$file" ) && applied="$applied $file"
rm -f $applied
```

即**返回 0 才删除**。钩子故意 `exit 1`，于是永久保留、每次开机都执行。
另有 `/etc/crontabs/root` 的 `@reboot` 幂等兜底。

合并区在 `/tmp/.wg-luci`（tmpfs，约 1MB），**不写 flash**。
7 处 bind mount：`/lib/netifd/proto`、`/www/.../protocol`、`/www/.../view`、
`/usr/share/luci/menu.d`、`/usr/share/rpcd/ucode`、`/usr/share/rpcd/acl.d`、`/usr/bin`。

`/usr/bin` 只有 9 个真实文件 + 59 个 busybox 符号链接（约 114KB），合并代价可忽略；
`wg` 与 `boringtun-cli` 用符号链接指回持久区，避免两份副本走样。

`wg-boot.sh` 幂等，且**已挂载时会把注入源重新叠加进合并区**，
所以升级无需 umount（`/lib/netifd/proto`、`/usr/share/rpcd/ucode` 被进程占用，通常卸不掉）。

**合并区丢失的兜底**：若挂载还在、但 `/tmp/.wg-luci` 被清掉（例如手工清理 `/tmp`），
挂载指向的是已删除的 inode，往原路径新建目录也透不过来。此时 `wg-boot.sh` 会
`umount -l` 惰性拆除后走完整重建，而不是静默跳过。这条分支在「卸载后重装」测试中实测触发过。

---

## 六、实机验证结果

| 项目 | 结果 |
|---|---|
| 7 处 bind mount | 全部成功，连跑两次幂等 |
| netifd 协议注册 | `get_proto_handlers` 含 `wireguard`（驱动界面下拉的数据源） |
| 协议 JS / 状态 JS | HTTP 200，35190 B / 5531 B |
| LuCI 菜单树 | 含 `admin/status/wireguard` 节点 |
| `getWgInstances`（官方 rpcd） | 单实例、无幻影 peer、公钥正确、peer 名取自 UCI `description` |
| netifd 接管 | `up:true`、`l3_device:wg0`、`proto:wireguard` |
| **隧道实通** | v4/v6 均 0% 丢包，收发对称增长 |
| **`wg` 命令行** | 无关网卡噪声消失、`wg0` 只打印一次、显示接口公钥 |
| **握手时间** | `latest handshake: 2 seconds ago`，受控重建落在 `[ifdown, 查询]` 窗口内 |
| `wireguard_watchdog` | 就位可执行，握手新鲜时不误判重解析 |
| 冷启动自建 | 拆掉 TUN 后仅 `ifup wg0` 即自动重建并恢复隧道 |
| **卸载后全新重装** | 删光 `/plugins/wg` 部署文件 + 钩子 + cron 行、拆净 7 处挂载后，`deploy.py --with-bin` 一次跑通，`verify.sh` 26/26；`/etc/config/network` MD5 全程未变 |
| **一键卸载** | `uninstall.py` 拆净 7 处挂载（两个被占用的走 `umount -l`）、摘钩子与 cron 行、删部署文件；`/etc/config` 全部 9 个文件 MD5 一致 |
| **卸载→安装→立刻验收** | 中间不加人工等待，`verify.sh` 自行等待接口就绪 5s、预热握手 2s 后 26/26 |
| **裸机一条命令** | 设备被清空（无 `bin/`、无钩子、无 cron）后，只用 `deploy.py --host … --password …`（**不加 `--with-bin`**）即自动补推二进制并装好，`verify.sh` 26/26 |
| 重启后开机自启 | 挂载全自动恢复、钩子保留、`wg0` 自动拉起、隧道实通 |
| **开机路径逐环节核验** | `/etc/config`、`/etc/uci-defaults`、`/etc/crontabs`、`/plugins` 均为 `mtd:plugins` 上的 jffs2（持久）；`/etc`、`/tmp` 为 tmpfs（重启即空）。`S10boot` < `S20network` < `S50cron` 且三者均已 enable；`wg0` `autostart:true` |
| **开机流程模拟** | 拆净 7 处挂载并删除合并区（等价刚开机），按 `boot` 原样 `( . ./zz-wg-luci )` 执行：待删列表为空 → 钩子保留 → 7 处挂载重建 → 重启 netifd 后 `verify.sh` 26/26 |
| 二进制安全 | `wg` armv5T 零 VFP；boringtun 的 184 条 VFP/NEON **全部**在 `ring_core_*_ChaCha20_ctr32_neon` 内，调用点由 `tst/beq` 能力检测门控 |

**隧道验证口径**：本机若挂在上级主路由下，对端网段（对端隧道网关的 v4 / v6 地址）
不开 VPN 也能 ping 通，所以必须用**源地址绑定**判定 —— `ping -I <本机隧道地址> <对端隧道地址>`，
源地址只存在于 `wg0`，且 `ip route get` 显示 `dev wg0`，收发计数对称增长。

实测反证（拆掉隧道后）：`wg0` 与隧道地址一并消失，`ip route get` 变为
`via <上游网关> dev eth0`，普通 ping 仍 0% 丢包（约 0.5ms），而源绑定 ping 直接
报 `can't set multicast source interface`（源地址不存在，无法绑定）。

**注意 traceroute 跳数在此拓扑下区分不了**：上游主路由既是默认网关又是隧道对端，
走隧道与走旁路都是 1 跳。要用地形判据请用 `ip route get`、源绑定，或 `traceroute -i wg0`。

**就绪判据**：TUN 设备是 proto 一开始就建好的，此时 netifd 可能仍在等 DNS 解析 endpoint
（日志 `Try again: <endpoint>`），peer 尚未下发。判断「装好了」必须同时满足
`ip link` 存在、`wg show <if> peers` 非空、`ubus call network.interface.<if> status` 报 `"up": true`；
只看设备存在会误判。实测从 `network restart` 到就绪约 5–7 秒。

修复前后对比（同一台设备）：

```
# 修复前
Unable to access interface lo: Protocol not supported
...（14 行同类噪声）
interface: wg0            ← 第一次
  latest handshake: 57 years, 14 days, ... ago
interface: wg0            ← 重复
  ...

# 修复后
interface: wg0
  public key: <本机接口公钥>
  listening port: 53205
peer: <对端公钥>
  latest handshake: 4 seconds ago
  transfer: 564 B received, 564 B sent
```

---

## 七、环境限制备忘（实测）

- 无 `base64` / `uudecode` / `openssl` / `python` / `xxd` / `od` / `usleep` / `resolveip` / `ubinfo` / `diff`
- `sleep` **不支持小数**；有 `setsid`（用于让 boringtun 脱离 netifd 进程组）
- 防火墙是 **fw3 + iptables-legacy**，不是 fw4/nftables
- LuCI 图标是 `.svg` 不是 `.png`
- **文件传输：SFTP 不可用，传统 SCP 可用**。SSH 服务端是 Dropbear v2025.89，
  `/usr/bin/scp` 是指向 `dropbear` 的符号链接（多调用二进制自带 scp），
  但没有 `sftp-server`，SFTP 子系统协商直接 EOF。
  OpenSSH **9.0 起客户端默认走 SFTP**，所以对这台要加 `-O` 强制传统协议：
  `scp -O 文件 root@<路由器>:/plugins/wg/`。用 WinSCP 则把协议选成 SCP。
- 本项目工具仍走 paramiko exec channel **裸二进制 `cat > file` + md5 校验**：
  不依赖远端任何额外二进制，且逐个文件校验，适合无人值守脚本。手工传文件用 `scp -O` 更省事。
- `resolveip` 缺失时官方 rpcd 的 `checkPeerHost` 返回 false，会自动退回按公钥匹配 peer 名，功能不受影响
- MTU 1420 = 1500 − 40(IPv6) − 8(UDP) − 32(WG)

---

## 八、尚未做的事

- **服务端形态**（挪到有公网 IPv6 的宽带后做远程接入）未配置验证；
  目标侧前缀、PD 委派、光猫是否放行入站 UDP 51820 均未实测
- **防火墙区域绑定**未实操；`wg0` 是正常 UCI 接口，理论上会出现在 LuCI 区域选择器里
- LuCI master 的 `watchdog` / `watchdog_interval` 两个选项在 25.12 shell proto 里无实现（上游同样如此）