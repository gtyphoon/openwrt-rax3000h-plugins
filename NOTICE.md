# 第三方组件与许可证

本仓库自身只包含**脚本、文档与注入层**（以及 wireguard 模块的两个上游补丁）。
各模块捆绑或原样分发的第三方文件，版权归各自作者所有，各自保留原许可。

## wireguard/

| 组件 | 上游 | 版本 | 许可证 | 本项目是否修改 |
|---|---|---|---|---|
| wireguard-tools（`wg`） | https://git.zx2c4.com/wireguard-tools | 1.0.20260223 | **GPL-2.0**（部分源文件标注 MIT） | 是，见 `wireguard/patches/0001-*.patch` |
| boringtun（`boringtun-cli`） | https://github.com/cloudflare/boringtun | 0.7.1 | **BSD-3-Clause** | 是，见 `wireguard/patches/0002-*.patch` |
| LuCI `luci-proto-wireguard` 前端与 rpcd | https://github.com/openwrt/luci | master（设备实测 `26.288.56989~75a306d`） | **Apache-2.0** | 否，原样使用 |
| netifd proto `wireguard.sh` | openwrt/openwrt，`openwrt-25.12` 分支 | 25.12 | Apache-2.0 | 是，两处，文件内以 `USERLAND:` 标注 |
| `wireguard_watchdog` | 同上 | 25.12 | GPL-2.0 | 否，原样使用 |
| 交叉工具链 | https://musl.cc `arm-linux-musleabi-cross` | GCC 11.2.1 | GPL 等 | 仅构建时使用，不随产物分发 |

### 分发义务（重要）

`wg` 是 **GPL-2.0**。如果在 GitHub Releases 里发布编译好的 `wg` 二进制，
GPLv2 第 3 条要求同时提供**对应的完整源码**，或一份有效的书面源码索取承诺。

本仓库 **`wireguard/src/` 已直接提供打好补丁的完整上游源码**（剔除了 `.git` 与构建产物 `target/`），
与 `wireguard/bin/` 里的二进制一一对应，因此源码随附义务已经满足。
`wireguard/src/PROVENANCE.txt` 记录了上游仓库地址、**精确 commit**、工具链版本、
完整构建命令与产物 SHA-256，可据此独立复核。

`wireguard/src/` 下另附两个 tarball，可直接作为 GitHub Release 附件：

- `wireguard-tools-1.0.20260223-patched.tar.gz`
- `boringtun-0.7.1-patched.tar.gz`

若改动了补丁，重新生成源码包：

```sh
cd wireguard/build && ./build.sh          # 使用 ../src，缺失时才从上游 clone
tar czf wireguard-tools-1.0.20260223-patched.tar.gz \
    --exclude='.git' -C ../src wireguard-tools
```

boringtun 是 BSD-3-Clause，分发二进制需保留其版权声明与许可证文本；
`wireguard/src/boringtun/LICENSE.md` 会随源码一并取得，建议同样附在 Release 中。

## maofan/

`maofan/inject/` 是以下三个上游包的原样解包（`maofan-boot.sh` 等注入脚本为本项目所写）：

| 组件 | 上游 | 许可证 | 本项目是否修改 |
|---|---|---|---|
| luci-theme-maofan（v1.3.6） | https://github.com/huladabang/luci-theme-maofan | 按其原许可（见上游仓库） | 否，原样使用 |
| luci-app-maofan / maofan-data | 同上 | 同上 | 否，原样使用 |

## ddns/

`ddns/inject/` 是 OpenWrt 25.12.6 官方 `arm_cortex-a9` 包的原样解包（注入脚本为本项目所写）：

| 组件 | 版本 | 许可证 | 本项目是否修改 |
|---|---|---|---|
| ddns-scripts / ddns-scripts-services | 2.8.7-3 | GPL-2.0 | 否，原样使用 |
| luci-app-ddns / luci-i18n-ddns-zh-cn | 26.363 | Apache-2.0 | 否，原样使用 |
| resolveip | 2 | GPL-2.0 | 否，原样使用 |

## hwaccel/

本模块自身脚本与前端文件为本项目所写（MIT），**仓库与 Release 不包含任何海思原厂二进制、
内核模块或驱动源码**。它通过 `/proc/hsan` 与 `/sys` 读取/写入设备原厂内核模块
（`hi_kcfe_lrn`、`hi_kcfe_lrn_l4`、`hi_lsw_pfe`、`hi_lsw_dp` 等）暴露的运行时接口，
这些基础模块随设备固件提供，不在本仓库分发。

可选的原厂扩展模块（CPU 调频、温控、L3/组播/VXLAN/HSLINK 共 12 个 `.ko`）同样
**不随本仓库或 Release 分发**；`hwaccel/extract_vendor_ko.py` 可在本机从用户自己的原厂
固件备份（UBI 分区 bin / SquashFS / tar / 解包目录）中提取到 `hwaccel/vendor-ko/`
（已排除在版本控制之外），`hwaccel/deploy.py` 也可用 `--ko-dir` 直接指向已有解包目录，
部署时再推送到设备 `/plugins/hwaccel/ko/`。这些模块的版权归设备厂商/原厂固件权利人所有，
使用者需自行确认其固件备份的合法来源与用途。

## 本项目自身代码

除上述第三方组件外，本仓库的脚本、注入层、构建工具与文档为 **MIT**（见 `LICENSE`），
与上游组件许可均兼容。

> 注：本项目的部分脚本与文档由 AI 协助编写，并经实机验证。
