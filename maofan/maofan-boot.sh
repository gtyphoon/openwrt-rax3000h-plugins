#!/bin/sh
# /plugins/maofan/maofan-boot.sh
#
# 把 MaoFan 主题与仪表盘注入只读 squashfs（bind mount，不需要 overlayfs）。
# 幂等，可反复执行。合并区在 /tmp（tmpfs），不写 flash。
#
# 与 WireGuard 注入的关系：
#   本脚本挂载的是「宽目录」（/usr/share、/www/luci-static），会盖住 wg 的
#   「窄目录」挂载（menu.d / acl.d / rpcd-ucode / protocol / view）。
#   因此每次新挂载宽目录后，必须拆掉被盖住的 wg 挂载并重跑 wg-boot.sh，
#   让它在新底座上重建 —— wg-boot 从当前可见内容复制，会连带保留本主题的文件。

ROOT=/plugins/maofan
INJ=$ROOT/inject
MERGE=/tmp/.maofan-luci
ROROOT=/tmp/.ro-root
FRESH=0

log() { logger -t maofan-boot -- "$*" 2>/dev/null; echo "maofan-boot: $*"; }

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
	# 不做 umount：目标被 uhttpd/rpcd 占用，umount -l 只会留下不生效的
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

# 三处宽目录即可覆盖全部落点：
#   /usr/libexec  -> maofan-run / maofan-upgrade.sh / rpcd/maofan
#   /usr/share    -> maofan/*.uc、themes/maofan/*.ut、menu.d、acl.d
#   /www/luci-static -> maofan/ 静态资源、resources/maofan、resources/view/maofan
bind_dir usrlibexec "$INJ/usr/libexec"     /usr/libexec
bind_dir usrshare   "$INJ/usr/share"       /usr/share
bind_dir wwwstatic  "$INJ/www/luci-static" /www/luci-static

# 本机覆盖文件：inject/ 保持上游原样，需要改上游文件的地方放 overrides/<合并区名>/…
# （overrides/usrshare/x 对应 /usr/share/x）。绑定后覆盖进合并区即可实时生效。
# 现有：snapshot.uc（存储 /plugins + 海思 WiFi 温度）、wallpapers.uc / sysauth.ut（Bing 壁纸本地缓存）。
for name in usrlibexec usrshare wwwstatic; do
	[ -d "$ROOT/overrides/$name" ] && cp -a "$ROOT/overrides/$name/." "$MERGE/$name/" 2>/dev/null
done

# /etc 是 tmpfs，重启即空，每次开机复原。
# 上游把每日流量统计和壁纸缓存放在 /etc/maofan，本机把它 bind 到 /plugins/maofan/etc 才能跨重启保留。
mkdir -p /etc/maofan "$ROOT/etc" 2>/dev/null
if [ ! /etc/maofan -ef "$ROOT/etc" ]; then
	for f in /etc/maofan/*; do
		[ -e "$f" ] || continue
		b="${f##*/}"
		[ -e "$ROOT/etc/$b" ] || cp -a "$f" "$ROOT/etc/$b" 2>/dev/null
	done
	mount --bind "$ROOT/etc" /etc/maofan 2>/dev/null || cp -a "$ROOT/etc/." /etc/maofan/ 2>/dev/null
fi
if [ ! -f /etc/config/maofan ]; then
	cp "$INJ/etc/config/maofan" /etc/config/maofan 2>/dev/null
fi
cp "$INJ/etc/init.d/maofan-collector" /etc/init.d/maofan-collector 2>/dev/null
chmod +x /etc/init.d/maofan-collector 2>/dev/null
/etc/init.d/maofan-collector enable >/dev/null 2>&1

# 单设备实时速率依赖 conntrack 计数（未装 nlbwmon 时的回退路径）
[ -w /proc/sys/net/netfilter/nf_conntrack_acct ] && \
	echo 1 > /proc/sys/net/netfilter/nf_conntrack_acct 2>/dev/null

# 重建被宽挂载盖住的 WireGuard 注入。
# wg-boot 用 -ef 判断自己的合并区是否还在生效位置，被盖住时会重新叠上来，
# 不需要（也不应该）先 umount。
if [ "$FRESH" = 1 ] && [ -x /plugins/wg/wg-boot.sh ]; then
	/plugins/wg/wg-boot.sh >/dev/null 2>&1
	log "已重建 WireGuard 注入"
fi
# 硬件加速页面是所有窄挂载里最晚的一层，宽挂载重建后同样要重新叠上来
if [ "$FRESH" = 1 ] && [ -x /plugins/hwaccel/hwaccel-boot.sh ]; then
	/plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
	log "已重建硬件加速注入"
fi

rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

exit 0