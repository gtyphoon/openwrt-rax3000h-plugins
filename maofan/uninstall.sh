#!/bin/sh
# /plugins/maofan/uninstall.sh [--keep-files]
#
# 卸载 MaoFan 主题与仪表盘，恢复 Bootstrap。
# 默认保留 /etc/config/maofan（主题设置与自定义设备名），重装即恢复。
# 不影响 WireGuard：拆掉宽挂载后会重跑 wg-boot.sh 复原其注入。

D=/plugins/maofan
KEEP=0
[ "$1" = "--keep-files" ] && KEEP=1

# 自搬到 /tmp 再执行：ash 边读边删自身脚本会中断
SELF=/tmp/.maofan-uninstall.sh
if [ "$0" != "$SELF" ]; then
	cp "$0" "$SELF" 2>/dev/null && chmod +x "$SELF" && exec "$SELF" "$@"
fi

echo "== 1/6 恢复原主题 =="
uci -q set luci.main.mediaurlbase='/luci-static/bootstrap'
uci -q delete luci.themes.Maofan
uci commit luci
echo "  当前 = $(uci get luci.main.mediaurlbase)"

echo
echo "== 2/6 停采集器 =="
/etc/init.d/maofan-collector stop >/dev/null 2>&1
/etc/init.d/maofan-collector disable >/dev/null 2>&1
rm -f /etc/init.d/maofan-collector
echo "  done"

echo
echo "== 3/6 摘开机钩子 =="
rm -f /etc/uci-defaults/zz-maofan-luci
if [ -f /etc/crontabs/root ]; then
	grep -vF "$D/maofan-boot.sh" /etc/crontabs/root > /tmp/.crontab.new 2>/dev/null
	cat /tmp/.crontab.new > /etc/crontabs/root
	rm -f /tmp/.crontab.new
	/etc/init.d/cron restart >/dev/null 2>&1
fi
echo "  done"

echo
echo "== 4/6 拆宽挂载 =="
if grep -qs " /etc/maofan " /proc/mounts; then
	umount /etc/maofan 2>/dev/null || umount -l /etc/maofan 2>/dev/null
	grep -qs " /etc/maofan " /proc/mounts && echo "  仍在 /etc/maofan" || echo "  已拆 /etc/maofan"
fi
for d in /www/luci-static /usr/share /usr/libexec; do
	if grep -qs " $d " /proc/mounts; then
		umount "$d" 2>/dev/null || umount -l "$d" 2>/dev/null
		grep -qs " $d " /proc/mounts && echo "  仍在 $d" || echo "  已拆 $d"
	fi
done
rm -rf /tmp/.maofan-luci 2>/dev/null

echo
echo "== 5/6 复原 WireGuard 注入 =="
if [ -x /plugins/wg/wg-boot.sh ]; then
	# 宽挂载拆掉后，wg 的窄挂载会重新露出；wg-boot 用 -ef 自行判断是否需要重建
	/plugins/wg/wg-boot.sh >/dev/null 2>&1
	echo "  已重跑 wg-boot.sh"
else
	echo "  未安装 WireGuard，跳过"
fi
if [ -x /plugins/hwaccel/hwaccel-boot.sh ]; then
	/plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
	echo "  已重跑 hwaccel-boot.sh"
fi

echo
echo "== 6/6 清理 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
/etc/init.d/uhttpd restart >/dev/null 2>&1
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null
if [ "$KEEP" = 1 ]; then
	echo "  保留 $D（--keep-files）"
else
	rm -rf "$D"
	echo "  已删除 $D"
fi
echo "  保留 /etc/config/maofan（主题设置与自定义设备名）"

echo
echo "完成。浏览器强制刷新（Ctrl+F5）回到 Bootstrap。"

#  detached 子壳清理自身
( sleep 1; rm -f "$SELF" ) >/dev/null 2>&1 &
exit 0