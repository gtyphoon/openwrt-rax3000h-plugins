# 第三方组件与许可证

本项目自身只包含**脚本、配置注入层与两个上游补丁**。分发的二进制由上游源码打补丁后交叉编译而来，
版权归各自作者所有。

| 组件 | 上游 | 版本 | 许可证 | 本项目是否修改 |
|---|---|---|---|---|
| wireguard-tools（`wg`） | https://git.zx2c4.com/wireguard-tools | 1.0.20260223 | **GPL-2.0**（部分源文件标注 MIT） | 是，见 `patches/0001-*.patch` |
| boringtun（`boringtun-cli`） | https://github.com/cloudflare/boringtun | 0.7.1 | **BSD-3-Clause** | 是，见 `patches/0002-*.patch` |
| LuCI `luci-proto-wireguard` 前端与 rpcd | https://github.com/openwrt/luci | master（设备实测 `26.288.56989~75a306d`） | **Apache-2.0** | 否，原样使用 |
| netifd proto `wireguard.sh` | openwrt/openwrt，`openwrt-25.12` 分支 | 25.12 | Apache-2.0 | 是，两处，文件内以 `USERLAND:` 标注 |
| `wireguard_watchdog` | 同上 | 25.12 | GPL-2.0 | 否，原样使用 |
| 交叉工具链 | https://musl.cc `arm-linux-musleabi-cross` | GCC 11.2.1 | GPL 等 | 仅构建时使用，不随产物分发 |

## 分发义务（重要）

`wg` 是 **GPL-2.0**。如果你在 GitHub Releases 里发布编译好的 `wg` 二进制，
GPLv2 第 3 条要求你同时提供**对应的完整源码**，或一份有效的书面源码索取承诺。

本仓库 **`src/` 已直接提供打好补丁的完整上游源码**（剔除了 `.git` 与构建产物 `target/`），
与 `bin/` 里的二进制一一对应，因此源码随附义务已经满足。
`src/PROVENANCE.txt` 记录了上游仓库地址、**精确 commit**、工具链版本、
完整构建命令与产物 SHA-256，可据此独立复核。

`src/` 下另附两个 tarball，可直接作为 GitHub Release 附件：

- `wireguard-tools-1.0.20260223-patched.tar.gz`
- `boringtun-0.7.1-patched.tar.gz`

若改动了补丁，重新生成源码包：

```sh
cd build && ./build.sh          # 使用 ../src，缺失时才从上游 clone
tar czf wireguard-tools-1.0.20260223-patched.tar.gz \
    --exclude='.git' -C ../src wireguard-tools
```

boringtun 是 BSD-3-Clause，分发二进制需保留其版权声明与许可证文本；
`src/boringtun/LICENSE.md` 会随源码一并取得，建议同样附在 Release 中。

## 本项目自身代码

除上述第三方组件外，本仓库的脚本与文档可自选许可证。建议 **MIT**，
与上游组件均兼容；确定后在仓库根目录添加 `LICENSE` 文件。

> 注：本项目的部分脚本与文档由 AI 协助编写，并经实机验证。