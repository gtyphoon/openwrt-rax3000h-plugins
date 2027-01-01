#!/bin/sh
# /plugins/wg/install.sh
#
# 一次性安装。装完之后用法与原生 OpenWrt 完全一致：
#   网络 -> 接口 -> 添加新接口 -> 协议选 "WireGuard VPN"
#   状态 -> WireGuard
#
# 重复执行安全。

D=/plugins/wg
HOOK=/etc/uci-defaults/zz-wg-luci

echo "== 1/5 检查文件 =="
miss=0
for f in \
	"$D/bin/wg" \
	"$D/bin/boringtun-cli" \
	"$D/ctl.sh" \
	"$D/wg-boot.sh" \
	"$D/inject/netifd-proto/wireguard.sh" \
	"$D/inject/www-protocol/wireguard.js" \
	"$D/inject/www-view-dir/wireguard/status.js" \
	"$D/inject/luci-menu/luci-proto-wireguard.json" \
	"$D/inject/rpcd-ucode/luci.wireguard" \
	"$D/inject/rpcd-acl/luci-wireguard.json"
do
	if [ -e "$f" ]; then
		echo "  ok   ${f#$D/}"
	else
		echo "  MISS ${f#$D/}"
		miss=1
	fi
done
[ "$miss" = 0 ] || { echo "文件不全，中止"; exit 1; }

echo
echo "== 2/5 授权 =="
chmod +x "$D/bin/wg" "$D/bin/boringtun-cli" "$D/ctl.sh" "$D/wg-boot.sh" "$D/install.sh" 2>/dev/null
chmod +x "$D/inject/netifd-proto/wireguard.sh"
echo "  done"

echo
echo "== 3/5 注册开机注入 =="
# /etc 是 tmpfs，重启即空；/etc/uci-defaults 在 jffs2 持久分区，
# 且由 /etc/init.d/boot 在 START=10 执行 —— 早于 S20network，
# 所以 netifd 启动时就能扫到 wireguard proto handler。
#
# boot 的 uci_apply_defaults() 逻辑是：
#     ( . "./$file" ) && applied="$applied $file"
#     rm -f $applied
# 即「脚本返回 0 才删除」。这里故意 exit 1，让钩子永久保留、每次开机都执行。
cat > "$HOOK" <<'EOF'
#!/bin/sh
# 用户态 WireGuard 的 LuCI 注入钩子。
# 故意以非零退出，使 /etc/init.d/boot 的 uci_apply_defaults 不删除本文件，
# 从而每次开机都在 netifd 启动前完成 bind mount。
[ -x /plugins/wg/wg-boot.sh ] && /plugins/wg/wg-boot.sh >/dev/null 2>&1
exit 1
EOF
chmod +x "$HOOK"
echo "  已写入 $HOOK（非零退出，永久保留）"

# 兜底：万一钩子被清掉，cron 在开机后再补一次（幂等）
mkdir -p /etc/crontabs
if ! grep -qF "$D/wg-boot.sh" /etc/crontabs/root 2>/dev/null; then
	echo "@reboot $D/wg-boot.sh >/dev/null 2>&1" >> /etc/crontabs/root
	echo "  已写入 @reboot 兜底"
fi
/etc/init.d/cron restart >/dev/null 2>&1

echo
echo "== 4/5 立即注入 =="
"$D/wg-boot.sh"

echo
echo "== 5/5 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
echo "  rpcd 已重启"
/etc/init.d/uhttpd restart >/dev/null 2>&1
echo "  uhttpd 已重启"
# netifd 只在进程启动时扫描 /lib/netifd/proto，首次安装必须重启一次
/etc/init.d/network restart >/dev/null 2>&1
echo "  network 已重启（netifd 重新扫描 proto 目录）"
sleep 3

echo
echo "== 结果 =="
for p in /lib/netifd/proto/wireguard.sh \
         /www/luci-static/resources/protocol/wireguard.js \
         /www/luci-static/resources/view/wireguard/status.js \
         /usr/share/luci/menu.d/luci-proto-wireguard.json \
         /usr/share/rpcd/ucode/luci.wireguard \
         /usr/share/rpcd/acl.d/luci-wireguard.json \
         /usr/bin/wg \
         /usr/bin/wireguard_watchdog
do
	[ -e "$p" ] && echo "  ok   $p" || echo "  FAIL $p"
done

echo
echo "  ubus 注册:"
ubus list 2>/dev/null | grep -c wireguard | sed 's/^/    luci.wireguard 对象数: /'

echo
echo "完成。浏览器打开 http://192.168.77.1 -> 网络 -> 接口 -> 添加新接口"
