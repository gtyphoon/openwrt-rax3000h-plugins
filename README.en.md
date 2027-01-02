# openwrt-rax3000h-plugins

[简体中文](README.md) | **English**

Four add-on modules for the **RAX3000H** running OpenWrt 25.12.6 / LuCI master /
Cortex-A9 soft-float — a box whose **kernel has no WireGuard, whose rootfs is a read-only
squashfs without overlayfs, and where opkg/apk cannot install packages**.

Everything ships as **bind-mount injection into the read-only rootfs**: no firmware
reflash, no overlayfs, merged directories live in `/tmp` (tmpfs, never flash), sources and
scripts live in the persistent `/plugins` partition. Once installed, each module behaves
exactly like stock OpenWrt.

| Module | What you get | Docs |
|---|---|---|
| **WireGuard** | Network → Interfaces → protocol "WireGuard VPN", Status → WireGuard, `wg` on the CLI | [wireguard/README.en.md](wireguard/README.en.md) |
| **MaoFan theme** | MaoFan (猫点饭) LuCI theme + dashboard | [maofan/README.md](maofan/README.md) |
| **DDNS** | Services → Dynamic DNS (ddns-scripts 2.8.7 + luci-app-ddns + Chinese UI) | [ddns/README.md](ddns/README.md) |
| **Hardware acceleration** | Status → Hardware Acceleration: live forwarding cockpit (KPIs, topology, trend chart, filterable flow table) + platform health (CPU frequency scaling, SoC and WiFi 2.4G/5G temperature, CFE acceleration libraries), with optional vendor modules for CPU scaling/thermal/L3/multicast/VXLAN/HSLINK | [hwaccel/README.md](hwaccel/README.md) |

Any module can be installed alone; all four can live together on one device.

> Upstream firmware: [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt); this repository is not a fork of it.
> Related firmware project: [gtyphoon/RAX3000H-ImmortalWrt](https://github.com/gtyphoon/RAX3000H-ImmortalWrt) already bundles a synchronized snapshot of these four modules under `plugins/` and packages them into its rootfs, so flashing that firmware requires no deploy scripts from this repository. This repo remains the standalone development/deployment source for existing RAX3000H OpenWrt installations. The currently bundled snapshot is recorded in the firmware's [`plugins/README.md`](https://github.com/gtyphoon/RAX3000H-ImmortalWrt/blob/main/plugins/README.md).

#### Related project introduction

[RAX3000H-ImmortalWrt](https://github.com/gtyphoon/RAX3000H-ImmortalWrt) adds device-specific optimizations beyond these four modules:

- **usteer roaming and band steering**: built-in `rax-hostapd-ubus` shim for vendor hostapd, enabling multi-AP roaming and 2.4/5 GHz band steering
- **5 GHz wireless optimization**: CN/HK country codes, HK DFS 100–144, 160 MHz; removes the vendor driver's ~60 s CAC wait so SSID/channel changes appear without a long delay
- **Wired Mesh / multi-AP roaming**: 802.11r / 802.11k / 802.11v, plus one-click bypass (AP / switch) mode
- **Wireless Mesh / backhaul (experimental)**: AP+STA repeater and `wwan` backhaul (stock driver lacks 802.11s / EasyMesh; wired backhaul recommended)
- **Performance and diagnostic tools**: built-in `iperf3`, `tcpdump-mini`, `curl`; web flashing and A/B dual-slot management
- **CPU scaling and thermal**: with the optional stock extension modules loaded, switch CPU frequency (800–1600 MHz, default 1.2 GHz) and view SoC / WiFi temperatures (the vendor `.ko` files are extracted automatically by the deploy script or firmware installer)

For these extra features, download the full firmware from [RAX3000H-ImmortalWrt Releases](https://github.com/gtyphoon/RAX3000H-ImmortalWrt/releases).

## Requirements

| Need | Detail |
|---|---|
| Device | RAX3000H with the firmware above |
| Free space in `/plugins` | WireGuard ~1.4 MB, MaoFan ~0.8 MB, DDNS ~0.2 MB, Hardware acceleration <0.1 MB (plus ~0.16 MB for automatically extracted vendor `.ko` files) |
| Device SSH | root password (scripts default to `root/root`) |
| Your computer | Python 3.8+ with `paramiko` |

No internet access is needed on the device.

## Install

Download `openwrt-rax3000h-plugins-release.zip` from
[Releases](https://github.com/gtyphoon/openwrt-rax3000h-plugins/releases/latest) and unzip,
or clone:

```sh
git clone https://github.com/gtyphoon/openwrt-rax3000h-plugins.git
cd openwrt-rax3000h-plugins
pip install paramiko
```

Run what you need (use your own IP and password; each is safe to re-run):

```sh
python wireguard/tools/deploy.py --host 192.168.77.1 --password root   # WireGuard
python maofan/deploy.py          --host 192.168.77.1 --password root   # MaoFan theme
python ddns/deploy.py            --host 192.168.77.1 --password root   # DDNS
python hwaccel/deploy.py         --host 192.168.77.1 --password root   # Hardware acceleration
```

The optional CPU scaling / thermal / L3 / multicast / VXLAN / HSLINK extensions need 12
`.ko` files from your own original firmware (not included in this repo or Release; see
`NOTICE.md`). When `hwaccel/vendor-ko/` is incomplete, `deploy.py` automatically extracts
them from the sibling `rax3000h-flasher/backup/mtd13-rootfsa.bin` into `hwaccel/vendor-ko/`
before pushing to the device. Standalone: `python hwaccel/extract_vendor_ko.py [--from backup]`.
When flashing a RAX3000H-ImmortalWrt build with this plugin integrated, the installer
extracts these modules automatically from the device's stock rootfs and stages them to
`/plugins/hwaccel/ko`; no separate deployment is needed.
See [hwaccel/README.md](hwaccel/README.md). For the full extraction, deployment and
troubleshooting workflow, see [Vendor extension module (.ko) extraction](docs/vendor-ko.md)
(Chinese).

Hard-refresh LuCI (Ctrl+F5) afterwards to see the new entries. Configuration and usage
for each module are in its own README.

## Self-checks (read-only)

```sh
python tools/rsh.py -f wireguard/tools/verify.sh   # WireGuard, 27 checks
python tools/rsh.py -f maofan/verify.sh            # MaoFan, 49 checks
python tools/rsh.py "sh /plugins/ddns/verify.sh"   # DDNS, 53 checks
python tools/rsh.py -f hwaccel/verify.sh           # Hardware acceleration, 105 checks
```

`tools/rsh.py` is the shared remote-shell helper: `python tools/rsh.py "command"` or
`-f script`.

## Uninstall

All modules keep their `/etc/config/` settings (interfaces, theme options, DDNS rules) by
default — a reinstall brings everything back. Uninstalling any module restores the
injections of the others. Uninstalling hardware acceleration removes only its LuCI page and
injection (including boot loading of the optional vendor modules); `/etc/config/network` and
the acceleration switch are untouched, and already-loaded modules/runtime tuning remain until
the next reboot.

```sh
python wireguard/tools/uninstall.py [--keep-files]
python tools/rsh.py "sh /plugins/maofan/uninstall.sh [--keep-files]"
python tools/rsh.py "sh /plugins/ddns/uninstall.sh [--keep-files]"
python tools/rsh.py "sh /plugins/hwaccel/uninstall.sh [--keep-files]"
```

## How the four coexist

All modules inject into the read-only rootfs, with different mount widths: DDNS (`/usr/lib`,
`/usr/bin`, `/usr/share`, `/www/luci-static`) > MaoFan (`/usr/libexec`, `/usr/share`,
`/www/luci-static`) > WireGuard (narrow dirs like `menu.d`, `rpcd`, `resources/*`) >
hardware acceleration (`menu.d`, `rpcd`, `resources/*`, four narrow dirs layered last on
top). A wider mount hides the narrower ones, so:

1. Boot hooks are named `zz-ddns-luci` < `zz-maofan-luci` < `zz-wg-luci` < `zzz-hwaccel-luci`,
   so the **widest mounts first, the narrowest last**
2. After mounting its own directories, each boot script re-runs the narrower modules' boot
   scripts (wide → narrow)
3. Merge directories are built in three layers: pristine read-only bottom
   (`/tmp/.ro-root`) → currently visible content → own injection; liveness is tested with
   `-ef`, not by reading the mount table
4. `/etc` is tmpfs, so init scripts, hotplug scripts and config are restored on every boot
   by the `zz-*` hooks plus an `@reboot` crontab entry

## Layout

```
wireguard/   WireGuard: prebuilt binaries, patched sources, injection layer, deploy tools
maofan/      MaoFan theme + dashboard injection
ddns/        DDNS (ddns-scripts + luci-app-ddns + resolveip)
hwaccel/     HiSilicon CFE / LSW PFE hardware acceleration cockpit + optional vendor loader (no `.ko` shipped)
tools/       rsh.py — shared remote-shell helper
NOTICE.md    third-party components and licenses
LICENSE      MIT (this project's own scripts and docs)
```

## License

This project's own scripts, injection layers, build tooling and documentation are **MIT**
(see [LICENSE](LICENSE)). Bundled third-party components retain their own licenses
(GPL-2.0 / BSD-3-Clause / Apache-2.0 etc.); see [NOTICE.md](NOTICE.md) for the full table.

## Disclaimer

An unofficial personal project, not affiliated with the device vendor, OpenWrt, or any
upstream project. Modifying router software carries risk — back up first, confirm your
model, and use at your own risk.
