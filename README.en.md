# Userspace WireGuard with the native LuCI UI (RAX3000H)

[简体中文](README.md) | **English**

WireGuard for OpenWrt devices whose **kernel has no WireGuard, whose root filesystem is
read-only without overlayfs, and where opkg cannot install packages** — behaving
**exactly like stock OpenWrt**.

Once installed, the router is just a normal OpenWrt box:

- **Network → Interfaces → Add new interface → protocol "WireGuard VPN"**
- **Status → WireGuard** for handshakes and traffic
- Type `wg` on the command line

No custom menu, no private config format, no `wg-quick`. Configuration lives in the
standard `/etc/config/network`, same as any official OpenWrt device.

Deployed and verified end-to-end on a RAX3000H
(OpenWrt 25.12.6 / LuCI master / Cortex-A9 soft-float).

> The firmware itself comes from
> [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt).
> This project is an **add-on that runs on that firmware**. It shares no code lineage
> with it and is not a fork.

---

## 1. Before you start

### Supported devices

- **RAX3000H** (China Mobile customised AX3000) running the firmware above
- Other devices with the same constraints may work, but the binaries are statically
  built for **Cortex-A9 soft-float (no VFP/NEON)**. Before porting, read
  [section 5](#5-why-this-exists) and `build/check-vfp.sh`

### Requirements

| Item | Requirement |
|---|---|
| Writable partition | `/plugins` with **≥ 2 MB free** (~1.3 MB binaries + ~60 KB injection layer) |
| Device SSH | Reachable, root password known |
| Your computer | Python 3.8+ with `paramiko` |
| A WireGuard config | A `*.conf` from your provider, or your server's public key / endpoint |

Installation needs **no internet on the device**, no opkg, no firmware change, no reflash.

---

## 2. Install

### Step 1 — Download

Grab `wireguard-luci-rax3000h-release.zip` from
**[Releases](https://github.com/gtyphoon/openwrt-userland-wireguard/releases/latest)**
and unzip it.

Or clone the repository — the contents are identical:

```sh
git clone https://github.com/gtyphoon/openwrt-userland-wireguard.git
cd openwrt-userland-wireguard
```

### Step 2 — Prepare Python on your computer

```sh
pip install paramiko
```

### Step 3 — One command

From the extracted directory (replace the IP and password with yours):

```sh
python tools/deploy.py --host 192.168.77.1 --password root
```

On Windows, `tools\deploy.py` works too.

**This single command does everything.** You do not need to copy any file by hand first:

1. Checks whether the device already has the binaries and **pushes them automatically**
   if missing (`bin/wg`, `bin/boringtun-cli`)
2. Immediately runs `--version` as a **SIGILL self-test**, confirming the binaries contain
   no instructions the CPU cannot execute
3. Pushes the injection layer and installer, **md5-verifying every file**
4. Registers the boot hook and **bind-mounts** the official LuCI components into their
   native paths
5. Restarts rpcd / uhttpd / netifd so the new protocol takes effect

A row of `ok` under `== 结果 ==` ("results") means it worked. Re-running is safe.

> Transfer is a raw binary stream plus md5, so it depends on no extra tooling on the
> device (this BusyBox has neither `base64` nor `openssl`, and there is no sftp-server).

---

## 3. Create the tunnel in LuCI

Open the router in a browser → **Network → Interfaces → Add new interface**:

1. Name it `wg0`, pick **WireGuard VPN** as the protocol, submit
2. **Fastest path**: on the *General Settings* tab click **Import configuration** and
   paste the whole `*.conf` from your provider. Private key, addresses, peer public key,
   preshared key, endpoint and AllowedIPs are filled in at once
3. Or fill it in manually:
   - **Private key** — your client private key
   - **IP addresses** — the tunnel address, e.g. `10.0.0.2/32` (add an IPv6 one if you have it)
   - **Listen port** — leave empty (a client does not need a fixed port)
   - **MTU** — `1420` is a good default
4. Switch to the **Peers** tab and add a peer: public key, preshared key (if any),
   allowed IPs, endpoint host and port, and set **Persistent keep alive** to `25`
5. On the **Firewall Settings** tab assign the interface to a zone (`lan`, or a new `vpn`
   zone) — otherwise traffic will not be forwarded
6. Save & Apply

Prefer the shell? UCI works exactly the same way:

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

### Check status

```sh
wg                          # same as on any OpenWrt
wg show wg0
```

Or in the browser: **Status → WireGuard**.

### Run the full self-check (read-only; changes nothing, restarts nothing)

```sh
python tools/rsh.py -f tools/verify.sh
```

It covers bind mounts, native paths, the boot hook, `wg` output, UAPI timestamps, the
rpcd backend, **source-bound** IPv4/IPv6 reachability, frontend assets and free space,
and prints "N passed / N failed" on the last line. Right after an interface is created it
waits for netifd to finish setup and warms up the handshake, so it will not false-alarm.

> The self-check currently targets the interface named `wg0`. If you used another name,
> change `IF=` on line 7 of `tools/verify.sh`.

### Proving traffic really goes through the tunnel

**A plain `ping` proves nothing** — if your router already sits behind the peer network,
those addresses are reachable without any VPN. Look for these three pieces of evidence:

```sh
ip route get 10.0.0.1              # should show dev wg0
ping -I 10.0.0.2 10.0.0.1          # bind the tunnel source address
wg show wg0 transfer               # rx and tx should grow symmetrically
```

### Persistence across reboots

**Nothing more to do after installation.** `/etc/config` lives on a persistent partition,
and the injection is restored by `/etc/uci-defaults/zz-wg-luci` **before** netifd starts,
with an `@reboot` cron entry as a fallback. The tunnel comes back on its own after a reboot.

### Uninstall

```sh
python tools/uninstall.py                # stop and delete the deployed files
python tools/uninstall.py --keep-files   # stop only, keep files for a quick reinstall
```

**Nothing under `/etc/config` is modified** — interface definitions, keys and peers are
preserved verbatim and come back on reinstall. The script md5-compares every file in
`/etc/config` and reports whether anything changed.

On the device you can also run `sh /plugins/wg/uninstall.sh [--keep-files]`.

### Upgrade / reinstall

```sh
python tools/deploy.py --host <IP> --password <PW>              # scripts and pages only
python tools/deploy.py --host <IP> --password <PW> --with-bin   # also replace binaries (stops the tunnel first)
```

By default existing binaries on the device are left alone, to avoid needless tunnel downtime.

### No Python? Install manually

Copy the two binaries from `bin/`, the `*.sh` files from `files/`, and the whole `inject/`
tree onto the device under `/plugins/wg/`, preserving the structure. Then:

```sh
chmod +x /plugins/wg/*.sh /plugins/wg/bin/* /plugins/wg/inject/netifd-proto/wireguard.sh
/plugins/wg/install.sh
```

> **Manual transfers must use `scp -O`.** The device runs Dropbear, which ships scp but
> no sftp-server, while OpenSSH ≥ 9.0 defaults to SFTP — without `-O` it fails.
> In WinSCP, select **SCP** as the protocol.

---

## 5. Why this exists

The constraints on this device are hard; every conventional route is a dead end:

| Constraint | Evidence measured on the device |
|---|---|
| Kernel has no WireGuard | `ip link add wgtest type wireguard` → `RTNETLINK: Not supported` |
| No overlayfs | `overlay` absent from `/proc/filesystems` |
| opkg cannot install | Feeds return 404; official `arm_cortex-a9` packages are hard-float, incompatible with this soft-float ABI |
| No VFP/NEON | `/proc/cpuinfo` Features has no vfp; any binary containing VFP instructions dies with SIGILL |

Hence the design: **a userspace implementation (boringtun) handles the crypto and UDP
traffic**, while **the official LuCI components are bind-mounted into the read-only
paths** — no overlayfs required, the merged directories live in tmpfs and never touch flash.

`wireguard-go` is not usable here: even built with `GOARM=5` it still contains 453 VFP
instructions and dies with SIGILL on launch.

---

## 6. What was changed

The diff is deliberately kept minimal, to stay auditable and easy to sync with upstream.

**Two upstream binary patches** (both genuine bugs, not workarounds):

1. **wireguard-tools** — when the kernel has no `wireguard` link kind, the kind filter on
   `RTM_GETLINK` is silently ignored and **all interfaces** are returned, so `wg` prints
   `Protocol not supported` for every unrelated interface and prints the userspace tunnel
   **twice**. Fixed by re-checking `IFLA_INFO_KIND` on the reply side. Also adds support for
   the UAPI `own_public_key` field, so implementations that only expose a public key can
   still display the interface key.
2. **boringtun** — the UAPI field `last_handshake_time_sec` must be an **absolute Unix
   timestamp**, but it was written as "time elapsed since the handshake", making `wg show`
   and LuCI report "57 years ago". Fixed by converting to an absolute timestamp.

**Only one locally modified file**: `files/inject/netifd-proto/wireguard.sh`, based on
official **openwrt-25.12** (matching the device firmware). It differs in exactly two
places, both marked `USERLAND:` in the file — link creation calls boringtun, teardown
stops boringtun. Everything else (keys, `syncconf`, addresses, routes, host dependency,
renew handler) is verbatim upstream.

**Everything else is verbatim upstream**: both frontend JS files, `menu.json`, `acl.json`,
rpcd's `luci.wireguard`, and `wireguard_watchdog`.

Details and the full verification log are in [README-LuCI.md](README-LuCI.md) (Chinese);
licensing and distribution obligations are in [NOTICE.md](NOTICE.md).

---

## 7. Layout

```
bin/            prebuilt soft-float static binaries (wg / boringtun-cli)
patches/        the two upstream patches
src/            complete patched upstream sources (GPL source offer) + PROVENANCE.txt
  ├── wireguard-tools/   1.0.20260223, with this project's changes
  ├── boringtun/         0.7.1, with this project's changes
  └── *.tar.gz           tarballs of the two trees above
build/          scripts to reproduce the binaries + VFP safety check
files/          injection layer
  ├── ctl.sh            boringtun process and TUN lifecycle
  ├── wg-boot.sh        bind-mount injection, idempotent, supports hot updates
  ├── install.sh        one-shot installer
  ├── uninstall.sh      one-shot uninstaller (never touches /etc/config)
  └── inject/           official files to land in the read-only area
tools/          deploy.py (push + install), uninstall.py, rsh.py (remote exec/push),
                verify.sh (read-only self-check)
ref/            upstream reference copies, for diffing
```

To rebuild the binaries (on Linux): `build/build.sh` uses the already-patched sources in
`src/` directly, with no network fetch. Validate the output with `build/check-vfp.sh`.

---

## 8. Known limitations

- **Performance**: pure-software ChaCha20-Poly1305 on a Cortex-A9, single-threaded,
  roughly 10–30 Mbps. Fine as a remote-management channel, not as your main download line
- **No `wg-quick`** (stock OpenWrt does not ship it either); everything goes through
  netifd + LuCI
- `/etc` is tmpfs; only `/plugins`, `/etc/config`, `/etc/uci-defaults`, `/etc/crontabs`
  and a few others persist
- **The Watchdog checkbox in LuCI master does nothing on 25.12** — the official 25.12
  shell proto never implemented it; this is not introduced by this project. For a
  re-resolve watchdog, add the upstream cron job:
  `echo '* * * * * /usr/bin/wireguard_watchdog' >> /etc/crontabs/root`

---

## Related projects and credits

- [Huge-Lee/RAX3000H-OpenWrt](https://github.com/Huge-Lee/RAX3000H-OpenWrt) — the firmware
  this project runs on. It keeps the vendor kernel and drivers while providing OpenWrt 25
  userspace and LuCI. Without it there would be no runtime for this project.
- [cloudflare/boringtun](https://github.com/cloudflare/boringtun) — the userspace WireGuard
  implementation.
- [wireguard-tools](https://git.zx2c4.com/wireguard-tools) — the `wg` command line.
- [OpenWrt / LuCI](https://github.com/openwrt/luci) — upstream of the frontend, rpcd and
  the netifd proto.

This project fixes two upstream bugs in the above (see `patches/`); contributions back
upstream are welcome.

## License

This project's own scripts, injection layer, build tooling and documentation are **MIT**
(see `LICENSE`).

Bundled third-party components **retain their own licenses** and are not covered by the
MIT grant: `wg` and the wireguard-tools sources are **GPL-2.0**, boringtun is
**BSD-3-Clause**, the LuCI components and netifd proto are **Apache-2.0**, and
`wireguard_watchdog` is **GPL-2.0**. See [NOTICE.md](NOTICE.md) for the full component
table and distribution obligations.

> `src/` ships the complete patched upstream sources with the repository, satisfying the
> source-accompaniment requirement of GPLv2 section 3.

## Disclaimer

An unofficial personal project, not affiliated with the device vendor, OpenWrt, or any of
the upstream projects above. Modifying router firmware carries risk — back up first and
confirm your device model. You use this project at your own risk.