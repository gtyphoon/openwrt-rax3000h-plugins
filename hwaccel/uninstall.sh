#!/bin/sh
# /plugins/hwaccel/uninstall.sh [--keep-files]
#
# 卸载硬件加速 LuCI 页面注入，恢复只有其它插件的状态。
# 不涉及 /etc/config/network，也不改原厂加速开关本身。
# 卸载后不再加载原厂扩展模块（调频/温控/L3/组播/VXLAN/HSLINK），已加载的模块
# 在本次运行期间保留，重启后自然消失；已写入的运行时 sysctl 同样在重启后复位。
# 不影响 WireGuard / MaoFan / DDNS：拆掉挂载后会按 宽→窄 顺序重跑它们的 boot 脚本。

D=/plugins/hwaccel
KEEP=0
[ "$1" = "--keep-files" ] && KEEP=1

# 自搬到 /tmp 再执行：ash 边读边删自身脚本会中断
SELF=/tmp/.hwaccel-uninstall.sh
if [ "$0" != "$SELF" ]; then
	cp "$0" "$SELF" 2>/dev/null && chmod +x "$SELF" && exec "$SELF" "$@"
fi

echo "== 1/6 摘开机钩子 =="
rm -f /etc/uci-defaults/zzz-hwaccel-luci
if [ -f /etc/crontabs/root ]; then
	grep -vF "$D/hwaccel-boot.sh" /etc/crontabs/root > /tmp/.crontab.new 2>/dev/null
	cat /tmp/.crontab.new > /etc/crontabs/root
	rm -f /tmp/.crontab.new
	/etc/init.d/cron restart >/dev/null 2>&1
fi
echo "  done"

echo
echo "== 2/6 拆挂载（先深后浅，同路径多层逐层拆净） =="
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
echo "  done"

echo
echo "== 3/6 清合并区 =="
rm -rf /tmp/.hwaccel-luci /tmp/.ddns-luci /tmp/.maofan-luci /tmp/.wg-luci 2>/dev/null
echo "  done"

echo
echo "== 4/6 复原其它注入（宽→窄） =="
if [ -x /plugins/ddns/ddns-boot.sh ]; then
	/plugins/ddns/ddns-boot.sh >/dev/null 2>&1
	echo "  已重跑 ddns-boot.sh（含 maofan / wg）"
	[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector start >/dev/null 2>&1
elif [ -x /plugins/maofan/maofan-boot.sh ]; then
	/plugins/maofan/maofan-boot.sh >/dev/null 2>&1
	echo "  已重跑 maofan-boot.sh"
	[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector start >/dev/null 2>&1
	if [ -x /plugins/wg/wg-boot.sh ]; then
		/plugins/wg/wg-boot.sh >/dev/null 2>&1
		echo "  已重跑 wg-boot.sh"
	fi
elif [ -x /plugins/wg/wg-boot.sh ]; then
	/plugins/wg/wg-boot.sh >/dev/null 2>&1
	echo "  已重跑 wg-boot.sh"
else
	echo "  无其它注入，跳过"
fi

echo
echo "== 5/6 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
/etc/init.d/uhttpd restart >/dev/null 2>&1
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null
echo "  done"

echo
echo "== 6/6 清理 =="
if [ "$KEEP" = 1 ]; then
	echo "  保留 $D（--keep-files）"
else
	rm -rf "$D"
	echo "  已删除 $D"
fi
echo "  未修改 /etc/config/network；原厂加速开关不变；重启后不再加载扩展模块"

echo
echo "完成。浏览器强制刷新（Ctrl+F5）。"

# detached 子壳清理自身
( sleep 1; rm -f "$SELF" ) >/dev/null 2>&1 &
exit 0
