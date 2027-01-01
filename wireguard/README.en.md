# Userspace WireGuard with the native LuCI UI (RAX3000H)

> The WireGuard module of [openwrt-rax3000h-plugins](../README.en.md); see also [MaoFan theme](../maofan/README.md) and [DDNS](../ddns/README.md).

[简体中文](README.md) | **English**

WireGuard for OpenWrt devices whose **kernel has no WireGuard, whose rootfs is read-only
without overlayfs, and where opkg cannot install packages** — behaving **exactly like
stock OpenWrt**.

Once installed it is just a normal OpenWrt box:

- **Network → Interfaces → Add new interface → protocol "WireGuard VPN"**
- **Status → WireGuard**
- Type `wg` on the command line

Configuration lives in the standard `/etc/config/network`. No custom menu, no private
format, no `wg-quick`.

Verified on real hardware: RAX3000H, OpenWrt 25.12.6 / LuCI master / Cortex-A9 soft-float.

> The firmware comes from
> [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt).
> This project is an add-on running on it — not a fork, no shared code lineage.

---

## 1. Before you start

Targets the **RAX3000H** (China Mobile customised AX3000) with the firmware above. Binaries
are statically built for **Cortex-A9 soft-float (no VFP/NEON)**; before porting, read
[section 5](#5-why-this-exists) and `wireguard/build/check-vfp.sh`.

| Need | Detail |
|---|---|
| `/plugins` with ≥ 2 MB free | 1.3 MB binaries + 60 KB injection layer |
| Device SSH | root password |
| Your computer | Python 3.8+ with `paramiko` |
| A WireGuard config | Your provider's `*.conf`, or the server's public key and endpoint |

No internet on the device, no opkg, no firmware change, no reflash.

---

## 2. Install

**1. Download** `openwrt-rax3000h-plugins-release.zip` from
[Releases](https://github.com/gtyphoon/openwrt-rax3000h-plugins/releases/latest)
and unzip, or clone:

```sh
git clone https://github.com/gtyphoon/openwrt-rax3000h-plugins.git
cd openwrt-rax3000h-plugins
```

**2. Install the dependency**

```sh
pip install paramiko
```

**3. One command** (use your own IP and password; `wireguard\tools\deploy.py` also works on Windows)

```sh
python wireguard/tools/deploy.py --host 192.168.77.1 --password root
```

It handles everything: pushes the binaries if missing → runs `--version` as a SIGILL
self-test → pushes the injection layer with per-file md5 verification → registers the boot
hook and bind-mounts → restarts rpcd / uhttpd / netifd.

A row of `ok` under `== 结果 ==` ("results") means success. Safe to re-run.

> Transfer is a raw binary stream plus md5, requiring no extra tooling on the device
> (this BusyBox has no `base64` or `openssl`, and there is no sftp-server).

---

## 3. Create the tunnel

**Network → Interfaces → Add new interface**, name `wg0`, protocol **WireGuard VPN**.

**Fastest**: on *General Settings* click **Import configuration** and paste your provider's
`*.conf` — private key, addresses, peer key, preshared key, endpoint and AllowedIPs are
filled in at once.

Or manually:

- **General Settings**: private key, IP addresses (e.g. `10.0.0.2/32`, plus an IPv6 one if
  you have it), MTU `1420`, listen port left empty
- **Peers**: public key, preshared key, allowed IPs, endpoint host and port, keep alive `25`
- **Firewall Settings**: assign a zone (`lan`, or a new `vpn` zone) — otherwise no forwarding

Save & Apply. The UCI equivalent:

```sh
uci set network.wg0=interface
uci set network.wg0.proto='wireguard'
uci set network.wg0.private_key='YOUR_PRIVATE_KEY'
uci add_list network.wg0.addresses='10.0.0.2/32'
uci set network.wg0.mtu='1420'
uci add network wireguard_wg0
uci set network.@wireguard_wg0[-1].public_key='PEER_PUBLIC_KEY'
uci add_list network.@wireguard_wg0[-1].allowed_ips='10.0.0.0/24'
uci set network.@wireguard_wg0[-1].endpoint_host='vpn.example.com'
uci set network.@wireguard_wg0[-1].endpoint_port='51820'
uci set network.@wireguard_wg0[-1].persistent_keepalive='25'
uci set network.@wireguard_wg0[-1].route_allowed_ips='1'
uci commit network
ifup wg0
```

---

## 4. Verify and use

**Status**: `wg show wg0`, or **Status → WireGuard** in the browser.

**Full self-check** (read-only; changes nothing, restarts nothing):

```sh
python tools/rsh.py -f wireguard/tools/verify.sh
```

Covers bind mounts, native paths, the boot hook, `wg` output, UAPI timestamps, the rpcd
backend, source-bound IPv4/IPv6 reachability, frontend assets and free space, ending with
"N passed / N failed". Right after an interface is created it waits for netifd and warms up
the handshake, so it will not false-alarm.

> The script targets `wg0`. For another name, change `IF=` on line 7 of `wireguard/tools/verify.sh`.

**Confirm traffic goes through the tunnel**:

```sh
ip route get 10.0.0.1              # should show dev wg0
ping -I 10.0.0.2 10.0.0.1          # bind the tunnel source address
wg show wg0 transfer               # rx and tx grow symmetrically
```

**Persistence**: nothing more to do. `/etc/config` is on a persistent partition, and the
injection is restored by `/etc/uci-defaults/zz-wg-luci` before netifd starts, with an
`@reboot` cron entry as fallback.

**Uninstall**:

```sh
python wireguard/tools/uninstall.py                # stop and delete deployed files
python wireguard/tools/uninstall.py --keep-files   # stop only, keep files
```

`/etc/config` is never touched — interfaces, keys and peers survive and return on reinstall.
The script md5-compares every config file and reports any change.
On the device: `sh /plugins/wg/uninstall.sh [--keep-files]`.

**Upgrade**: `deploy.py` updates scripts and pages only; add `--with-bin` to also replace the
binaries (stops the tunnel first).

**Manual install** (no Python): copy the two binaries from `bin/`, the `*.sh` files from
`files/`, and the whole `inject/` tree to `/plugins/wg/`, preserving structure. Then:

```sh
chmod +x /plugins/wg/*.sh /plugins/wg/bin/* /plugins/wg/inject/netifd-proto/wireguard.sh
/plugins/wg/install.sh
```

> **Use `scp -O`.** Dropbear ships scp but no sftp-server, while OpenSSH ≥ 9.0 defaults to
> SFTP. In WinSCP, select SCP.

---

## 5. Why this exists

| Constraint | Measured on the device |
|---|---|
| Kernel has no WireGuard | `ip link add wgtest type wireguard` → `RTNETLINK: Not supported` |
| No overlayfs | `overlay` absent from `/proc/filesystems` |
| opkg cannot install | Feeds 404; official `arm_cortex-a9` packages are hard-float, incompatible with this soft-float ABI |
| No VFP/NEON | `/proc/cpuinfo` Features has no vfp; binaries with VFP instructions die with SIGILL |

So: **boringtun does the crypto and UDP traffic**, while **the official LuCI components are
bind-mounted into the read-only paths** — no overlayfs needed, merged directories live in
tmpfs and never touch flash.

`wireguard-go` is unusable here: even with `GOARM=5` it still contains 453 VFP instructions
and dies with SIGILL on launch.

---

## 6. What was changed

The diff is deliberately minimal, to stay auditable and easy to sync upstream.

**Two upstream patches**, both genuine bugs:

1. **wireguard-tools** — with no `wireguard` link kind in the kernel, the kind filter on
   `RTM_GETLINK` is ignored and all interfaces are returned, so `wg` prints
   `Protocol not supported` for every unrelated interface and prints the userspace tunnel
   twice. Fixed by re-checking `IFLA_INFO_KIND` on the reply side; also adds UAPI
   `own_public_key` support so implementations exposing only a public key can display it.
2. **boringtun** — UAPI's `last_handshake_time_sec` must be an absolute Unix timestamp, but
   it held "time since handshake", making `wg show` and LuCI report "57 years ago".
   Fixed by converting to an absolute timestamp.

**One locally modified file**: `wireguard/files/inject/netifd-proto/wireguard.sh`, based on official
**openwrt-25.12**. Two differences, both marked `USERLAND:` — link creation calls boringtun,
teardown stops it. Keys, `syncconf`, addresses, routes, host dependency and renew handler
are verbatim upstream.

**Everything else is verbatim upstream**: both frontend JS files, `menu.json`, `acl.json`,
rpcd's `luci.wireguard`, `wireguard_watchdog`.

Details and verification log: [README-LuCI.md](README-LuCI.md) (Chinese).
Licensing and distribution obligations: [NOTICE.md](../NOTICE.md).

---

## 7. Layout

This module lives under `wireguard/`; see the [repository README](../README.en.md) for the others.

```
wireguard/
├── bin/            prebuilt soft-float static binaries (wg / boringtun-cli)
├── patches/        the two upstream patches
├── src/            complete patched upstream sources (GPL source offer) + PROVENANCE.txt
│   ├── wireguard-tools/   1.0.20260223
│   ├── boringtun/         0.7.1
│   └── *.tar.gz           tarballs of the two trees
├── build/          scripts to reproduce the binaries + VFP safety check
├── files/          injection layer
│   ├── ctl.sh            boringtun process and TUN lifecycle
│   ├── wg-boot.sh        bind-mount injection, idempotent, hot-updatable
│   ├── install.sh        one-shot installer
│   ├── uninstall.sh      one-shot uninstaller (never touches /etc/config)
│   └── inject/           official files landing in the read-only area
├── tools/          deploy.py, uninstall.py, verify.sh
├── ref/            upstream reference copies, for diffing
└── README*.md      this module's docs
```

`tools/rsh.py` at the repository root is the shared remote-shell helper used by all three modules.

Rebuild (on Linux): `wireguard/build/build.sh` uses the patched sources in `src/` directly, no network
fetch; validate the output with `wireguard/build/check-vfp.sh`.

---

## 8. Known limitations

- **Performance**: software ChaCha20-Poly1305 on Cortex-A9, single-threaded, roughly
  10–30 Mbps — fine for remote management, not as a main download line
- **No `wg-quick`** (stock OpenWrt does not ship it either); everything goes through netifd + LuCI
- `/etc` is tmpfs; only `/plugins`, `/etc/config`, `/etc/uci-defaults`, `/etc/crontabs` and a
  few others persist
- **The Watchdog checkbox in LuCI master does nothing on 25.12** — the official shell proto
  never implemented it; not introduced here. For a re-resolve watchdog add the cron job:
  `echo '* * * * * /usr/bin/wireguard_watchdog' >> /etc/crontabs/root`

---

## Credits

- [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt) — the firmware
  this runs on; keeps the vendor kernel and drivers while providing OpenWrt 25 userspace and LuCI
- [cloudflare/boringtun](https://github.com/cloudflare/boringtun) — userspace WireGuard
- [wireguard-tools](https://git.zx2c4.com/wireguard-tools) — the `wg` command line
- [OpenWrt / LuCI](https://github.com/openwrt/luci) — upstream of the frontend, rpcd and netifd proto

The two upstream fixes are in `wireguard/patches/`; contributions back upstream are welcome.

## License

This project's own scripts, injection layer, build tooling and documentation are **MIT**
(see `LICENSE`).

Bundled third-party components **retain their own licenses**: wireguard-tools and `wg` are
**GPL-2.0**, boringtun is **BSD-3-Clause**, LuCI components and the netifd proto are
**Apache-2.0**, `wireguard_watchdog` is **GPL-2.0**. Full table in [NOTICE.md](../NOTICE.md).

`wireguard/src/` ships the complete patched upstream sources, satisfying the source-accompaniment
requirement of GPLv2 section 3.

## Disclaimer

An unofficial personal project, not affiliated with the device vendor, OpenWrt, or the
upstream projects above. Modifying router firmware carries risk — back up first, confirm
your model, and use at your own risk.