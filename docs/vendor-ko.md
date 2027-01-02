# 原厂扩展模块（`.ko`）提取与部署

`hwaccel` 的 CPU 调频、SoC/WiFi 温控、L3、组播、VXLAN、HSLINK 能力依赖
RAX3000H 原厂 rootfs 自带的 12 个内核模块。这些 `.ko` 的版权归设备厂商所有，
本仓库、Release 和固件公开镜像都不包含它们，只能从用户自己的原厂固件中提取。

相关代码：

- 独立插件项目提取：`hwaccel/extract_vendor_ko.py`
- 独立插件项目部署：`hwaccel/deploy.py`
- 设备侧自动补齐与加载：`hwaccel/vendor-extra.sh`
- 集成固件安装器提取：固件项目的 `tools/firmware/installer-overlay/ram-init`、
  `tools/firmware/installer-overlay/usr/sbin/rax-extract-hwaccel-ko`

## 涉及的 12 个模块

原厂位置：`/lib/hisilicon/ko/` 与 `/lib/modules/5.10.0/`。

```text
hi_efuse.ko
hi_kpmupwm.ko
pwm-regulator.ko
hi_clk_corrector.ko
hi_cpufreq.ko
hi_kcfe_lrn_l3.ko
hi_kcfe_lrn_mc.ko
hi_kcfe_mc_list.ko
hi_kcfe_lrn_vxlan.ko
hi_khslink.ko
hi_knet_cdev.ko
hi_tvsensor.ko
```

## 方式一：刷入集成固件（自动提取）

刷入 `RAX3000H-ImmortalWrt` 固件时，安装器会自动完成，不需要手工复制：

1. 首次安装时，临时安装器挂载本机原厂 rootfs，把 12 个 `.ko` 提取到
   `/plugins/openwrt/vendor/hwaccel-ko/`。
2. 开机后内置的 `hwaccel/vendor-extra.sh` 会把缺失文件补齐到
   `/plugins/hwaccel/ko/`，再按原厂依赖顺序加载。
3. 旧版安装升级时，如果原厂 rootfs 还保留在另一个槽位
   （`mtd14/rootfsb` 或 `mtd13/rootfsa`），安装器会尝试从中补提取；
   如果两个槽位都已被 OpenWrt 覆盖，则改用方式二从电脑侧备份提取。

## 方式二：独立插件项目（从备份自动提取并推送）

适用于已经运行 OpenWrt、只单独安装插件的设备。

### 准备

- 已安装 Python 3.8+ 与 `paramiko`（`pip install paramiko`）
- 有一份自己的原厂 rootfs 备份，通常是刷机脚本生成的
  `backup/mtd13-rootfsa.bin`（也可以是 `mtd14-rootfsb.bin` 或其它槽位的原厂备份）
- 提取需要 `unsquashfs`：
  - Linux：安装 `squashfs-tools`，例如 `sudo apt install squashfs-tools`
  - Windows：在 WSL 中安装 `squashfs-tools`，脚本会自动调用 WSL 的 `unsquashfs`

### 部署脚本自动提取

直接运行部署脚本即可。如果 `hwaccel/vendor-ko/` 缺少模块，`deploy.py` 会先尝试
从默认路径提取，再推送到设备并安装：

```sh
python hwaccel/deploy.py --host 192.168.77.1 --password root
```

默认备份路径是仓库同级的：

```text
../rax3000h-flasher/backup/mtd13-rootfsa.bin
```

如果备份在其它位置，先单独提取，再运行部署脚本：

```sh
python hwaccel/extract_vendor_ko.py --from /path/to/mtd13-rootfsa.bin
python hwaccel/deploy.py --host 192.168.77.1 --password root
```

Windows 示例：

```powershell
python hwaccel/extract_vendor_ko.py --from "D:\router-backup\mtd13-rootfsa.bin"
python hwaccel/deploy.py --host 192.168.77.1 --password root
```

### 提取脚本做了什么

`extract_vendor_ko.py` 只读取备份里的 12 个文件，不整包解出 rootfs：

1. 读取原厂 rootfs 分区备份；如果是 UBI 备份，按 UBI EC/VID 头重组出
   里面的 SquashFS 镜像。
2. 调用 `unsquashfs -ll` 查找上述 12 个 `.ko` 的实际路径。
3. 只解出这些 `.ko` 到 `hwaccel/vendor-ko/`。
4. `deploy.py` 会把它们推送到设备 `/plugins/hwaccel/ko/`，不进入仓库与 Release。
   `hwaccel/vendor-ko/` 已在 `.gitignore` 中。

## 方式三：已有 `.ko` 时手工放入

如果已经从自己的备份或其它可信来源得到了这 12 个 `.ko`，也可以手工放到设备：

```sh
ssh root@192.168.77.1 'mkdir -p /plugins/hwaccel/ko'
scp hwaccel/vendor-ko/*.ko root@192.168.77.1:/plugins/hwaccel/ko/
ssh root@192.168.77.1 'sh /plugins/hwaccel/install.sh'
```

或者放入后直接重启，开机钩子会调用 `vendor-extra.sh` 加载。

## 验证

在设备上检查模块是否就绪：

```sh
ls /plugins/hwaccel/ko/*.ko | wc -l          # 应为 12
grep -E '^(hi_cpufreq|hi_tvsensor) ' /proc/modules
cat /tmp/hwaccel-vendor.log
```

运行插件自检：

```sh
sh /plugins/hwaccel/verify.sh
```

电脑侧也可运行：

```sh
python tools/rsh.py -f hwaccel/verify.sh
```

## 常见问题

- **提示找不到原厂备份**：检查 `--from` 路径；或把 `mtd13-rootfsa.bin` 放到仓库同级的
  `rax3000h-flasher/backup/`。
- **提示 `unsquashfs` 不存在**：Linux 安装 `squashfs-tools`；Windows 在 WSL 中安装。
- **解出的模块不足 12 个**：确认备份确实是 RAX3000H 原厂 rootfs，而不是已经刷成
  OpenWrt 的 rootfs 备份。
- **两个原厂槽位都已被覆盖**：安装器无法自动补提取，请使用自己的原厂备份按方式二提取。
- **模块已放进 `ko/` 但调频页面仍显示未加载**：查看
  `/tmp/hwaccel-vendor.log`，确认基础转发模块 `hi_kcfe_lrn`、`hi_kcfe_pub`、
  `ksecurec`、`hi_kpie`、`hi_basic` 已加载；必要时重启后再看。
- **不要把 `.ko` 提交到 Git 或上传到公开 Release**：它们是厂商私有二进制，
  仓库不负责再分发。
