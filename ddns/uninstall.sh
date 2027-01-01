#!/bin/sh
# /plugins/ddns/uninstall.sh [--keep-files]
#
# 卸载 DDNS 注入，恢复只读原貌。
# 默认保留 /etc/config/ddns（你的 DDNS 账号与规则），重装即恢复。
# 不影响 WireGuard / MaoFan：拆掉挂载后会重跑 maofan-boot.sh、wg-boot.sh 复原它们的注入。

D=/plugins/ddns
KEEP=0
[ "$1" = "--keep-files" ] && KEEP=1

# 自搬到 /tmp 再执行：ash 边读边删自身脚本会中断
SELF=/tmp/.ddns-uninstall.sh
if [ "$0" != "$SELF" ]; then
	cp "$0" "$SELF" 2>/dev/null && chmod +x "$SELF" && exec "$SELF" "$@"
fi

echo "== 1/7 停服务 =="
/etc/init.d/ddns stop >/dev/null 2>&1
/etc/init.d/ddns disable >/dev/null 2>&1
rm -f /etc/init.d/ddns /etc/rc.d/S95ddns
rm -f /etc/hotplug.d/iface/95-ddns
echo "  done"

echo
echo "== 2/7 摘开机钩子 =="
rm -f /etc/uci-defaults/zz-ddns-luci
rm -f /etc/uci-defaults/50-ddns-migrate-retry-count
if [ -f /etc/crontabs/root ]; then
	grep -vF "$D/ddns-boot.sh" /etc/crontabs/root > /tmp/.crontab.new 2>/dev/null
	cat /tmp/.crontab.new > /etc/crontabs/root
	rm -f /tmp/.crontab.new
	/etc/init.d/cron restart >/dev/null 2>&1
fi
echo "  done"

echo
echo "== 3/7 拆挂载（先深后浅，同路径多层逐层拆净） =="
# 每层重跑/安装都会在顶层再叠一层 bind，umount 一次只拆最上面一层，所以逐层循环。
# 普通 umount 报忙时先惰性拆除；惰性拆除后的条目仍占着路径（源显示 //deleted），
# 下一轮普通 umount 再把它真正摘掉。连续两次只能惰性就放弃该路径，避免死循环。
for d in /lib/netifd/proto \
         /usr/share/luci/menu.d /usr/share/rpcd/ucode /usr/share/rpcd/acl.d \
         /www/luci-static/resources/protocol /www/luci-static/resources/view \
         /usr/libexec /usr/bin /usr/lib /usr/share /www/luci-static
do
	n=0
	lazy=0
	while grep -qs " $d " /proc/mounts; do
		if umount "$d" 2>/dev/null; then
			n=$((n + 1)); lazy=0; continue
		fi
		if umount -l "$d" 2>/dev/null; then
			lazy=$((lazy + 1))
			[ "$lazy" -ge 2 ] && break
			continue
		fi
		break
	done
	[ "$n" -gt 0 ] && echo "  已拆 $d ×$n"
done

# 扫尾：把残留的 //deleted 惰性挂载（路径上方仍压着它的）再从顶层摘掉
i=0
while [ $i -lt 30 ]; do
	i=$((i + 1))
	paths=$(awk '$4 ~ /\/\/deleted$/ {print $5}' /proc/self/mountinfo | sort -u)
	[ -z "$paths" ] && break
	left=0
	for p in $paths; do
		umount "$p" 2>/dev/null || { umount -l "$p" 2>/dev/null; left=1; }
	done
	[ "$left" = 1 ] && break
done
if [ -n "$(awk '$4 ~ /\/\/deleted$/ {print $5}' /proc/self/mountinfo)" ]; then
	echo "  仍有 //deleted 残留（重启后自动清空）"
fi

echo
echo "== 4/7 清合并区 =="
rm -rf /tmp/.ddns-luci /tmp/.maofan-luci /tmp/.wg-luci /tmp/.hwaccel-luci 2>/dev/null
echo "  done"

echo
echo "== 5/7 复原其它注入 =="
if [ -x /plugins/maofan/maofan-boot.sh ]; then
	/plugins/maofan/maofan-boot.sh >/dev/null 2>&1
	echo "  已重跑 maofan-boot.sh"
	# maofan-boot 就地重写 collector.uc 可能让采集器退出，且它只 enable 不 start
	[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector start >/dev/null 2>&1
fi
if [ -x /plugins/wg/wg-boot.sh ]; then
	/plugins/wg/wg-boot.sh >/dev/null 2>&1
	echo "  已重跑 wg-boot.sh"
fi
if [ -x /plugins/hwaccel/hwaccel-boot.sh ]; then
	/plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
	echo "  已重跑 hwaccel-boot.sh"
fi
[ -x /plugins/maofan/maofan-boot.sh ] || [ -x /plugins/wg/wg-boot.sh ] || [ -x /plugins/hwaccel/hwaccel-boot.sh ] || echo "  无其它注入，跳过"

echo
echo "== 6/7 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
/etc/init.d/uhttpd restart >/dev/null 2>&1
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null
echo "  done"

echo
echo "== 7/7 清理 =="
if [ "$KEEP" = 1 ]; then
	echo "  保留 $D（--keep-files）"
else
	rm -rf "$D"
	echo "  已删除 $D"
fi
echo "  保留 /etc/config/ddns（DDNS 账号与规则）"

echo
echo "完成。浏览器强制刷新（Ctrl+F5）。"

# detached 子壳清理自身
( sleep 1; rm -f "$SELF" ) >/dev/null 2>&1 &
exit 0
