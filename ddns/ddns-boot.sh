#!/bin/sh
# /plugins/ddns/ddns-boot.sh
#
# 把 DDNS（ddns-scripts 2.8.7 + luci-app-ddns + 中文翻译 + resolveip）
# 注入只读 squashfs（bind mount，不需要 overlayfs）。幂等，可反复执行。
# 合并区在 /tmp（tmpfs），不写 flash；注入源 /plugins/ddns/inject 在 jffs2 持久区。
#
# 挂的是四个「宽目录」，会盖住 wg / maofan 自己的挂载：
#   /usr/lib          -> /usr/lib/ddns/*.sh、/usr/lib/lua/luci/i18n/ddns.zh-cn.lmo
#   /usr/bin          -> ddns、resolveip（调用时 wg-boot 会再叠回去，带上自己的 wg/boringtun-cli）
#   /usr/share        -> ddns/default/*.json、ddns/version、menu.d、acl.d、rpcd/ucode/ddns.uc
#   /www/luci-static  -> view/ddns/overview.js、view/status/include/70_ddns.js
# 每次新挂后，按「宽→窄」顺序重跑 maofan-boot、wg-boot，让它们的窄挂载重新叠在最上层。
#
# 开机顺序由 uci-defaults 文件名保证：zz-ddns-luci < zz-maofan-luci < zz-wg-luci

ROOT=/plugins/ddns
INJ=$ROOT/inject
MERGE=/tmp/.ddns-luci
ROROOT=/tmp/.ro-root
FRESH=0

log() { logger -t ddns-boot -- "$*" 2>/dev/null; echo "ddns-boot: $*"; }

# 只读底层原貌：对 / 做非递归 bind，不带子挂载，能看到被盖住的原始文件。
# 合并区必须以它为底，否则当前可见树一旦残缺，复制会把残缺固化，原文件永久丢失。
ro_root() {
	[ -f "$ROROOT/etc/openwrt_release" ] && return 0
	mkdir -p "$ROROOT" 2>/dev/null
	mount --bind / "$ROROOT" 2>/dev/null
	[ -f "$ROROOT/etc/openwrt_release" ]
}

# bind_dir <名字> <注入源> <只读目标>
bind_dir() {
	name="$1"; src="$2"; dst="$3"

	[ -d "$src" ] || { log "skip $name: 无注入源"; return 0; }
	[ -d "$dst" ] || { log "skip $name: 目标不存在 $dst"; return 0; }

	# 判据是「合并区就是目标路径当前内容」，不能只看 /proc/mounts：
	# 惰性拆除的残留条目仍占着同一路径，只看挂载表会误判为已生效。
	if [ -d "$MERGE/$name" ] && [ "$dst" -ef "$MERGE/$name" ]; then
		ro_root && cp -a "$ROROOT$dst/." "$MERGE/$name/" 2>/dev/null
		cp -a "$src/." "$MERGE/$name/" 2>/dev/null
		return 0
	fi
	# 不做 umount：目标被 rpcd/uhttpd 占用，umount -l 只会留下不生效的
	# //deleted 残留。直接把新合并区叠在最上层即可。
	[ -d "$MERGE/$name" ] || log "$name: 重新建立注入"

	work="$MERGE/$name"
	mkdir -p "$work" || return 1
	# 底层原貌 -> 当前可见（含其它组件注入）-> 自己的注入
	ro_root && cp -a "$ROROOT$dst/." "$work/" 2>/dev/null
	cp -a "$dst/." "$work/" 2>/dev/null
	cp -a "$src/." "$work/" 2>/dev/null || { log "$name: 叠加失败"; return 1; }

	if mount --bind "$work" "$dst" 2>/dev/null; then
		log "bind $dst"
		FRESH=1
		return 0
	fi
	log "$name: bind 失败"
	return 1
}

mkdir -p "$MERGE"

bind_dir usrlib    "$INJ/usr/lib"         /usr/lib
bind_dir usrbin    "$INJ/usr/bin"         /usr/bin
bind_dir usrshare  "$INJ/usr/share"       /usr/share
bind_dir wwwstatic "$INJ/www/luci-static" /www/luci-static

# ---------------- /etc（tmpfs，重启即空，每次开机复原） ----------------
if [ ! -f /etc/config/ddns ]; then
	cp "$INJ/etc/config/ddns" /etc/config/ddns 2>/dev/null
fi
cp "$INJ/etc/init.d/ddns" /etc/init.d/ddns 2>/dev/null
chmod +x /etc/init.d/ddns 2>/dev/null
/etc/init.d/ddns enable >/dev/null 2>&1

if [ -d /etc/hotplug.d/iface ]; then
	cp "$INJ/etc/hotplug.d/iface/95-ddns" /etc/hotplug.d/iface/95-ddns 2>/dev/null
	chmod +x /etc/hotplug.d/iface/95-ddns 2>/dev/null
fi

# 重建被宽挂载盖住的 maofan / WireGuard 注入（宽→窄）。
# 它们都用 -ef 判断自己的合并区是否还在生效位置，被盖住时会重新叠上来，
# 不需要（也不应该）先 umount。
if [ "$FRESH" = 1 ]; then
	if [ -x /plugins/maofan/maofan-boot.sh ]; then
		/plugins/maofan/maofan-boot.sh >/dev/null 2>&1
		# maofan-boot 会就地重写合并区里的 collector.uc，运行中的采集器可能因此退出，
		# 且它自己只 enable 不 start，这里补一次（已运行则无副作用）。
		[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector start >/dev/null 2>&1
		log "已重跑 maofan-boot"
	fi
	if [ -x /plugins/wg/wg-boot.sh ]; then
		/plugins/wg/wg-boot.sh >/dev/null 2>&1
		log "已重跑 wg-boot"
	fi
	# 硬件加速模块是最晚挂的窄层，跟在宽挂载/wg 之后重建
	if [ -x /plugins/hwaccel/hwaccel-boot.sh ]; then
		/plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
		log "已重跑 hwaccel-boot"
	fi
fi

rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

exit 0
