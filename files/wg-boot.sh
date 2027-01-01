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

log() { logger -t wg-boot -- "$*" 2>/dev/null; echo "wg-boot: $*"; }

# bind_dir <名字> <注入源目录> <只读目标目录>
bind_dir() {
	name="$1"; src="$2"; dst="$3"

	[ -d "$src" ] || { log "skip $name: 无注入源 $src"; return 0; }
	[ -d "$dst" ] || { log "skip $name: 目标不存在 $dst"; return 0; }

	# 已挂载：只把注入源重新叠加进合并区，使升级无需 umount 即可生效
	# （/lib/netifd/proto、/usr/share/rpcd/ucode 等被进程占用，通常卸不掉）
	if grep -qs " $dst " /proc/mounts; then
		if [ -d "$MERGE/$name" ]; then
			cp -a "$src/." "$MERGE/$name/" 2>/dev/null
			return 0
		fi
		# 挂载还在但合并区已被清掉（例如 /tmp 被清理）：
		# 此时挂载指向已删除的 inode，往原路径新建目录也透不过来，
		# 必须惰性拆除后走下面的完整重建。
		log "$name: 合并区丢失，惰性拆除后重建"
		umount -l "$dst" 2>/dev/null
	fi

	work="$MERGE/$name"
	mkdir -p "$work" || return 1

	# 先把目标目录原内容整体搬过来，再叠加我们的文件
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

	if grep -qs " $dst " /proc/mounts; then
		if [ -d "$work" ]; then
			[ -d "$INJ/usr-bin" ] && { cp -a "$INJ/usr-bin/." "$work/" 2>/dev/null; chmod +x "$work"/* 2>/dev/null; }
			ln -sf "$WGROOT/bin/wg"            "$work/wg"
			ln -sf "$WGROOT/bin/boringtun-cli" "$work/boringtun-cli"
			return 0
		fi
		log "usrbin: 合并区丢失，惰性拆除后重建"
		umount -l "$dst" 2>/dev/null
	fi

	mkdir -p "$work" || return 1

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

exit 0
