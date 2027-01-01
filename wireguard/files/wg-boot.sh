#!/bin/sh
# /plugins/wg/wg-boot.sh
#
# 把用户态 WireGuard 的 LuCI 组件注入只读 squashfs（bind mount，不需要 overlayfs）。
# 幂等：已挂载则跳过；可反复执行。
#
# 合并区放 /tmp（tmpfs），不写 flash，每次开机重新生成。
# 注入源 /plugins/wg/inject 在 jffs2 持久分区。

WGROOT=/plugins/wg
INJ=$WGROOT/inject
MERGE=/tmp/.wg-luci
ROROOT=/tmp/.ro-root

log() { logger -t wg-boot -- "$*" 2>/dev/null; echo "wg-boot: $*"; }

# 只读底层的原貌视图：对 / 做非递归 bind，不带任何子挂载，
# 因此能看到 squashfs 里被我们盖住的原始文件。
# 合并区必须以它为底，否则一旦当前可见树被别的挂载弄残缺，
# 复制就会把残缺固化下来，原始文件永久丢失。
ro_root() {
	[ -f "$ROROOT/etc/openwrt_release" ] && return 0
	mkdir -p "$ROROOT" 2>/dev/null
	mount --bind / "$ROROOT" 2>/dev/null
	[ -f "$ROROOT/etc/openwrt_release" ]
}

# bind_dir <名字> <注入源目录> <只读目标目录>
bind_dir() {
	name="$1"; src="$2"; dst="$3"

	[ -d "$src" ] || { log "skip $name: 无注入源 $src"; return 0; }
	[ -d "$dst" ] || { log "skip $name: 目标不存在 $dst"; return 0; }

	# 已挂载：只把注入源重新叠加进合并区，使升级无需 umount 即可生效
	# （/lib/netifd/proto、/usr/share/rpcd/ucode 等被进程占用，通常卸不掉）
	#
	# 判据必须是「合并区就是目标路径当前内容」，不能只看 /proc/mounts 有没有这一行：
	#   - 惰性拆除（umount -l）后的残留条目仍占着同一路径；
	#   - 若别的组件在更上层目录（如 /usr/share、/www/luci-static）挂了 bind，
	#     我们的挂载会被盖住，路径上看到的已不是合并区。
	# 这两种情况下走快路径会静默失效。-ef 比对设备号+inode，能准确区分。
	if [ -d "$MERGE/$name" ] && [ "$dst" -ef "$MERGE/$name" ]; then
		# 顺带补齐底层原文件，使残缺的合并区能自愈
		ro_root && cp -a "$ROROOT$dst/." "$MERGE/$name/" 2>/dev/null
		cp -a "$src/." "$MERGE/$name/" 2>/dev/null
		return 0
	fi

	# 不是我们的合并在最上层（未挂载 / 被更宽的 bind 盖住 / 合并区曾丢失）。
	# 这里不做 umount：目标目录常被 netifd、rpcd 占用，umount -l 只会留下
	# 不生效的 //deleted 残留条目。直接把新合并区叠在最上层即可生效。
	[ -d "$MERGE/$name" ] || log "$name: 重新建立注入"

	work="$MERGE/$name"
	mkdir -p "$work" || return 1

	# 三层叠加，顺序不能反：
	#   1) 只读底层原貌 —— 保证原始文件一个不少
	#   2) 当前可见内容 —— 带上别的组件（如主题）已注入的文件
	#   3) 我们自己的注入
	ro_root && cp -a "$ROROOT$dst/." "$work/" 2>/dev/null
	cp -a "$dst/." "$work/" 2>/dev/null
	cp -a "$src/." "$work/" 2>/dev/null || { log "$name: 叠加失败"; return 1; }

	if mount --bind "$work" "$dst" 2>/dev/null; then
		log "bind $dst"
		return 0
	fi

	log "$name: bind 失败"
	return 1
}

mkdir -p "$MERGE"

bind_dir netifd   "$INJ/netifd-proto" /lib/netifd/proto
bind_dir protocol "$INJ/www-protocol" /www/luci-static/resources/protocol
bind_dir view     "$INJ/www-view-dir" /www/luci-static/resources/view
bind_dir menu     "$INJ/luci-menu"    /usr/share/luci/menu.d
bind_dir ucode    "$INJ/rpcd-ucode"   /usr/share/rpcd/ucode
bind_dir acl      "$INJ/rpcd-acl"     /usr/share/rpcd/acl.d

# /usr/bin：原生 wireguard-tools 把 wg 装在这里，PATH 里能直接敲 wg。
# 用符号链接指回持久区，避免二进制两份副本走样。
# /usr/bin 只有 9 个真实文件 + 59 个 busybox 符号链接（约 114KB），合并代价可忽略。
bind_usrbin() {
	dst=/usr/bin
	work="$MERGE/usrbin"

	if [ -d "$work" ] && [ "$dst" -ef "$work" ]; then
		ro_root && cp -a "$ROROOT$dst/." "$work/" 2>/dev/null
		[ -d "$INJ/usr-bin" ] && { cp -a "$INJ/usr-bin/." "$work/" 2>/dev/null; chmod +x "$work"/* 2>/dev/null; }
		ln -sf "$WGROOT/bin/wg"            "$work/wg"
		ln -sf "$WGROOT/bin/boringtun-cli" "$work/boringtun-cli"
		return 0
	fi
	if grep -qs " $dst " /proc/mounts; then
		log "usrbin: 重新建立注入"
	fi

	mkdir -p "$work" || return 1

	ro_root && cp -a "$ROROOT$dst/." "$work/" 2>/dev/null
	cp -a "$dst/." "$work/" 2>/dev/null
	# 官方 wireguard_watchdog 等附属脚本（若提供）
	if [ -d "$INJ/usr-bin" ]; then
		cp -a "$INJ/usr-bin/." "$work/" 2>/dev/null
		chmod +x "$work"/* 2>/dev/null
	fi
	ln -sf "$WGROOT/bin/wg"            "$work/wg"
	ln -sf "$WGROOT/bin/boringtun-cli" "$work/boringtun-cli"

	if mount --bind "$work" "$dst" 2>/dev/null; then
		log "bind $dst (wg 就位)"
		return 0
	fi

	log "usrbin: bind 失败"
	return 1
}

bind_usrbin

# LuCI 菜单/ACL 缓存
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

# 若装了硬件加速页面（最晚挂的窄层），在本模块挂载后把它重新叠到最上层
if [ -x /plugins/hwaccel/hwaccel-boot.sh ]; then
	/plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
fi

exit 0
