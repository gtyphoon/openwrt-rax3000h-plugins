#!/bin/sh
# /plugins/wg/uninstall.sh —— 一键卸载
#
#   sh uninstall.sh                停用并删除部署文件（保留 backup/）
#   sh uninstall.sh --keep-files   只停用，保留 /plugins/wg 文件便于随时重装
#
# **绝不修改 /etc/config 下的任何配置**（network、firewall、dhcp…）。
# 接口定义、密钥、peer 全部原样留着，重装后自动恢复。
# 脚本结束时会自动比对 /etc/config 全部文件的 MD5 并报告。

KEEP=0
[ "$1" = "--keep-files" ] && KEEP=1

WGROOT=/plugins/wg
MERGE=/tmp/.wg-luci
HOOK=/etc/uci-defaults/zz-wg-luci

# 要删 /plugins/wg 里的文件时，先把自己搬到 /tmp 再执行，
# 避免 ash 边读边删导致脚本执行到一半断掉。
if [ "$0" != "/tmp/.wg-uninstall.sh" ]; then
	cp "$0" /tmp/.wg-uninstall.sh 2>/dev/null && exec sh /tmp/.wg-uninstall.sh "$@"
fi

echo "== 0/6 记录配置指纹（卸载不得改动）=="
md5sum /etc/config/* > /tmp/.wg-cfg-before 2>/dev/null
wc -l < /tmp/.wg-cfg-before | sed 's/^/  已记录配置文件数: /'

echo
echo "== 1/6 停隧道（只动运行态，不改配置）=="
IFACES=$(uci show network 2>/dev/null | sed -n "s/^network\.\([^.=]*\)\.proto='wireguard'$/\1/p")
if [ -n "$IFACES" ]; then
	for i in $IFACES; do
		echo "  ifdown $i"
		ifdown "$i" 2>/dev/null
	done
	sleep 2
	for i in $IFACES; do
		[ -x "$WGROOT/ctl.sh" ] && "$WGROOT/ctl.sh" stop "$i" 2>/dev/null
	done
	sleep 1
else
	echo "  UCI 中没有 wireguard 接口"
fi
if pidof boringtun-cli >/dev/null 2>&1; then
	echo "  仍有 boringtun 残留，强制停止"
	kill $(pidof boringtun-cli) 2>/dev/null
	sleep 1
fi
pidof boringtun-cli >/dev/null 2>&1 && echo "  警告：boringtun 仍在运行" || echo "  boringtun 已停"

echo
echo "== 2/7 拆除 bind mount =="
# 每层重跑/安装都会在顶层再叠一层 bind，且 hwaccel / ddns / maofan 等其它模块
# 可能叠在本模块之上，umount 一次只能拆最上面一层，所以逐层循环拆净；
# 被 netifd/rpcd 占住的用惰性拆除，不要为此停 network（会断掉 SSH）。
for d in /lib/netifd/proto \
         /www/luci-static/resources/protocol \
         /www/luci-static/resources/view \
         /usr/share/luci/menu.d \
         /usr/share/rpcd/ucode \
         /usr/share/rpcd/acl.d \
         /usr/bin ; do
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
rm -rf "$MERGE" /tmp/.ddns-luci /tmp/.maofan-luci /tmp/.hwaccel-luci
echo "  合并区已清理"

echo
echo "== 3/7 摘除开机自启 =="
rm -f "$HOOK"
[ -e "$HOOK" ] && echo "  钩子删除失败" || echo "  已删 $HOOK"
if [ -f /etc/crontabs/root ]; then
	# 只过滤本方案那一行，其它条目原样保留
	grep -vF "$WGROOT/wg-boot.sh" /etc/crontabs/root > /tmp/.wg-cron 2>/dev/null
	cat /tmp/.wg-cron > /etc/crontabs/root
	rm -f /tmp/.wg-cron
	echo "  已从 crontab 摘除 @reboot（其它条目保留）"
fi
/etc/init.d/cron restart >/dev/null 2>&1

echo
echo "== 4/7 删除部署文件 =="
if [ "$KEEP" = 1 ]; then
	echo "  --keep-files：保留 $WGROOT，可随时 install.sh 重装"
else
	rm -rf "$WGROOT/bin"
	rm -rf "$WGROOT/inject"
	rm -f  "$WGROOT/ctl.sh"
	rm -f  "$WGROOT/wg-boot.sh"
	rm -f  "$WGROOT/install.sh"
	rm -f  "$WGROOT/uninstall.sh"
	echo "  已删除 bin/ inject/ 与三个脚本"
	[ -d "$WGROOT/backup" ] && echo "  已保留 $WGROOT/backup（旧二进制与配置备份）"
fi

echo
echo "== 5/7 复原其它注入（宽→窄） =="
# 先临时挪走 wg-boot.sh，避免 ddns/maofan 的 boot 脚本又把它重跑回来
DISABLED_WGBOOT=0
if [ "$KEEP" = 1 ] && [ -e "$WGROOT/wg-boot.sh" ]; then
	mv "$WGROOT/wg-boot.sh" "$WGROOT/wg-boot.sh.uninstall" && DISABLED_WGBOOT=1
fi
if [ -x /plugins/ddns/ddns-boot.sh ]; then
	/plugins/ddns/ddns-boot.sh >/dev/null 2>&1
	echo "  已重跑 ddns-boot.sh（含 maofan / hwaccel）"
	[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector start >/dev/null 2>&1
else
	if [ -x /plugins/maofan/maofan-boot.sh ]; then
		/plugins/maofan/maofan-boot.sh >/dev/null 2>&1
		echo "  已重跑 maofan-boot.sh"
		[ -x /etc/init.d/maofan-collector ] && /etc/init.d/maofan-collector start >/dev/null 2>&1
	fi
	if [ -x /plugins/hwaccel/hwaccel-boot.sh ]; then
		/plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
		echo "  已重跑 hwaccel-boot.sh"
	fi
	if [ ! -x /plugins/maofan/maofan-boot.sh ] && [ ! -x /plugins/hwaccel/hwaccel-boot.sh ]; then
		echo "  无其它注入，跳过"
	fi
fi
if [ "$DISABLED_WGBOOT" = 1 ] && [ -e "$WGROOT/wg-boot.sh.uninstall" ]; then
	mv "$WGROOT/wg-boot.sh.uninstall" "$WGROOT/wg-boot.sh"
fi

echo
echo "== 6/7 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
echo "  rpcd 已重启"
/etc/init.d/uhttpd restart >/dev/null 2>&1
echo "  uhttpd 已重启"
/etc/init.d/network restart >/dev/null 2>&1
echo "  network 已重启（netifd 丢掉 wireguard proto）"
sleep 3
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

echo
echo "== 7/7 结果核对 =="
bad=0
for p in /lib/netifd/proto/wireguard.sh \
         /www/luci-static/resources/protocol/wireguard.js \
         /www/luci-static/resources/view/wireguard/status.js \
         /usr/share/luci/menu.d/luci-proto-wireguard.json \
         /usr/share/rpcd/ucode/luci.wireguard \
         /usr/share/rpcd/acl.d/luci-wireguard.json \
         /usr/bin/wg \
         /usr/bin/wireguard_watchdog ; do
	if [ -e "$p" ]; then echo "  仍在 $p"; bad=1; else echo "  已清 $p"; fi
done
n=$(awk '$4 ~ /^\/\.wg-luci\// {c++} END{print c+0}' /proc/self/mountinfo)
[ "$n" = 0 ] && echo "  注入挂载已清空" || { echo "  仍有 $n 处注入挂载"; bad=1; }

echo
echo "-- 配置文件完整性 --"
md5sum /etc/config/* > /tmp/.wg-cfg-after 2>/dev/null
# 本机 BusyBox 没有 diff，用「清单自身的 md5」比对
BEFORE=$(md5sum < /tmp/.wg-cfg-before | cut -d' ' -f1)
AFTER=$(md5sum < /tmp/.wg-cfg-after | cut -d' ' -f1)
if [ "$BEFORE" = "$AFTER" ]; then
	echo "  /etc/config 全部文件 MD5 一致，配置未被改动"
else
	echo "  警告：配置发生变化"
	echo "  卸载前："; cat /tmp/.wg-cfg-before
	echo "  卸载后："; cat /tmp/.wg-cfg-after
	bad=1
fi
rm -f /tmp/.wg-cfg-before /tmp/.wg-cfg-after

echo
if [ "$bad" = 0 ]; then
	echo "卸载完成。UCI 里的接口定义与密钥原样保留，重装后自动恢复。"
else
	echo "卸载完成，但有上面标注的残留项，请检查。"
fi
# 自身在 /tmp，交给 detached 子壳稍后清理，避免边读边删
( sleep 1; rm -f /tmp/.wg-uninstall.sh ) >/dev/null 2>&1 &
exit 0