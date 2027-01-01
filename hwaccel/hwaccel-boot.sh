#!/bin/sh
# /plugins/hwaccel/hwaccel-boot.sh
#
# 把硬件加速 LuCI 页面注入只读 squashfs（bind mount，不需要 overlayfs）。
# 幂等，可反复执行。合并区放 /tmp（tmpfs），不写 flash；
# 注入源 /plugins/hwaccel/inject 在 jffs2 持久区。
#
# 本模块只挂 4 个窄目录，位于宽挂载（ddns / maofan）和 wg 之后：
#   /usr/share/luci/menu.d            -> luci-app-hwaccel.json
#   /www/luci-static/resources/view   -> hwaccel/status.js、status/include/75_hwaccel.js
#   /usr/share/rpcd/ucode             -> luci.hwaccel
#   /usr/share/rpcd/acl.d             -> luci-app-hwaccel.json
#
# 开机顺序由 uci-defaults 文件名保证：zz-ddns-luci < zz-maofan-luci < zz-wg-luci < zzz-hwaccel-luci

ROOT=/plugins/hwaccel
INJ=$ROOT/inject
MERGE=/tmp/.hwaccel-luci
ROROOT=/tmp/.ro-root

log() { logger -t hwaccel-boot -- "$*" 2>/dev/null; echo "hwaccel-boot: $*"; }

# 只读底层原貌：对 / 做非递归 bind，不带子挂载，能看到被盖住的原始文件。
# 合并区必须以它为底，否则当前可见树一旦残缺，复制会把残缺固化，原文件永久丢失。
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

	# 判据是「合并区就是目标路径当前内容」，不能只看 /proc/mounts：
	# 惰性拆除的残留条目仍占着同一路径；被更宽的 bind 盖住时路径上看到的
	# 也不是合并区。这两种情况走快路径都会静默失效。
	if [ -d "$MERGE/$name" ] && [ "$dst" -ef "$MERGE/$name" ]; then
		ro_root && cp -a "$ROROOT$dst/." "$MERGE/$name/" 2>/dev/null
		cp -a "$src/." "$MERGE/$name/" 2>/dev/null
		return 0
	fi

	[ -d "$MERGE/$name" ] || log "$name: 重新建立注入"

	work="$MERGE/$name"
	mkdir -p "$work" || return 1

	# 三层叠加：只读底层原貌 -> 当前可见内容（含其它组件注入）-> 本模块注入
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

bind_dir menu  "$INJ/luci-menu"    /usr/share/luci/menu.d
bind_dir view  "$INJ/www-view-dir" /www/luci-static/resources/view
bind_dir ucode "$INJ/rpcd-ucode"   /usr/share/rpcd/ucode
bind_dir acl   "$INJ/rpcd-acl"     /usr/share/rpcd/acl.d

# LuCI 菜单/模块缓存
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

# 原厂扩展模块（调频/温控/L3/组播/VXLAN/HSLINK）与调优：异步执行，不阻塞页面注入
if [ -x "$ROOT/vendor-extra.sh" ] && [ "${HWACCEL_SKIP_VENDOR:-0}" != 1 ]; then
	( "$ROOT/vendor-extra.sh" >/tmp/hwaccel-vendor.log 2>&1 ) &
fi

exit 0
