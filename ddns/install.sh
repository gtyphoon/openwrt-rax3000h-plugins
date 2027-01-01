#!/bin/sh
# /plugins/ddns/install.sh
#
# 一次性安装 DDNS（ddns-scripts 2.8.7 + LuCI 页面 + 中文翻译 + resolveip）。
# 重复执行安全；不改 /etc/config/ddns（已存在则保留）。
# 装完在 LuCI「服务 → 动态 DNS」里配置，与原生 OpenWrt 用法一致。

D=/plugins/ddns
HOOK=/etc/uci-defaults/zz-ddns-luci

echo "== 1/6 检查文件 =="
miss=0
for f in \
	"$D/ddns-boot.sh" \
	"$D/inject/usr/lib/ddns/dynamic_dns_functions.sh" \
	"$D/inject/usr/lib/ddns/dynamic_dns_updater.sh" \
	"$D/inject/usr/lib/ddns/dynamic_dns_lucihelper.sh" \
	"$D/inject/usr/bin/ddns" \
	"$D/inject/usr/bin/resolveip" \
	"$D/inject/usr/share/ddns/default/dynv6.com.json" \
	"$D/inject/usr/share/luci/menu.d/luci-app-ddns.json" \
	"$D/inject/usr/share/rpcd/acl.d/luci-app-ddns.json" \
	"$D/inject/usr/share/rpcd/ucode/ddns.uc" \
	"$D/inject/www/luci-static/resources/view/ddns/overview.js" \
	"$D/inject/www/luci-static/resources/view/status/include/70_ddns.js" \
	"$D/inject/etc/init.d/ddns" \
	"$D/inject/etc/hotplug.d/iface/95-ddns"
do
	if [ -e "$f" ]; then echo "  ok   ${f#$D/}"; else echo "  MISS ${f#$D/}"; miss=1; fi
done
[ "$miss" = 0 ] || { echo "文件不全，中止"; exit 1; }

echo
echo "== 2/6 授权 =="
chmod +x "$D"/*.sh 2>/dev/null
chmod +x "$D/inject/usr/bin/ddns" \
         "$D/inject/usr/bin/resolveip" \
         "$D/inject/usr/lib/ddns/dynamic_dns_functions.sh" \
         "$D/inject/usr/lib/ddns/dynamic_dns_updater.sh" \
         "$D/inject/usr/lib/ddns/dynamic_dns_lucihelper.sh" \
         "$D/inject/etc/init.d/ddns" \
         "$D/inject/etc/hotplug.d/iface/95-ddns" \
         "$D/inject/etc/uci-defaults/50-ddns-migrate-retry-count" 2>/dev/null
chmod +x "$D/inject/usr/bin/ddns" "$D/inject/usr/bin/resolveip" 2>/dev/null
echo "  done"

echo
echo "== 3/6 注册开机注入 =="
# 名字以 zz-ddns 开头，字典序早于 zz-maofan-luci、zz-wg-luci：
# 开机时本模块（最宽的 /usr/lib、/usr/bin、/usr/share、/www/luci-static）先挂，
# maofan 再叠 /usr/share、/www/luci-static，WireGuard 最后叠窄目录。
# 故意 exit 1，使 boot 的 uci_apply_defaults 不删除本文件。
cat > "$HOOK" <<'EOF'
#!/bin/sh
[ -x /plugins/ddns/ddns-boot.sh ] && /plugins/ddns/ddns-boot.sh >/dev/null 2>&1
exit 1
EOF
chmod +x "$HOOK"
echo "  已写入 $HOOK（非零退出，永久保留）"

mkdir -p /etc/crontabs
if ! grep -qF "$D/ddns-boot.sh" /etc/crontabs/root 2>/dev/null; then
	echo "@reboot $D/ddns-boot.sh >/dev/null 2>&1" >> /etc/crontabs/root
	echo "  已写入 @reboot 兜底"
fi
/etc/init.d/cron restart >/dev/null 2>&1

echo
echo "== 4/6 立即注入 =="
"$D/ddns-boot.sh"
# 单次迁移脚本（上游 uci-defaults，配置无旧字段时是空操作，跑完自行删除）
cp "$D/inject/etc/uci-defaults/50-ddns-migrate-retry-count" /etc/uci-defaults/ 2>/dev/null
chmod +x /etc/uci-defaults/50-ddns-migrate-retry-count 2>/dev/null

echo
echo "== 5/6 服务注册 =="
[ -f "$D/inject/usr/share/ddns/version" ] || echo "  WARN 缺少 version 文件"
echo "  ddns-scripts $(cat /usr/share/ddns/version 2>/dev/null || echo '?')"

echo
echo "== 6/6 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
echo "  rpcd 已重启"
/etc/init.d/uhttpd restart >/dev/null 2>&1
echo "  uhttpd 已重启"
rm -f /tmp/luci-indexcache* 2>/dev/null
rm -rf /tmp/luci-modulecache 2>/dev/null

echo
echo "== 结果 =="
for p in /usr/lib/ddns/dynamic_dns_updater.sh \
         /usr/bin/ddns \
         /usr/bin/resolveip \
         /usr/share/ddns/default/dynv6.com.json \
         /usr/share/luci/menu.d/luci-app-ddns.json \
         /usr/share/rpcd/acl.d/luci-app-ddns.json \
         /usr/share/rpcd/ucode/ddns.uc \
         /www/luci-static/resources/view/ddns/overview.js \
         /www/luci-static/resources/view/status/include/70_ddns.js \
         /etc/init.d/ddns \
         /etc/hotplug.d/iface/95-ddns \
         /etc/config/ddns
do
	[ -e "$p" ] && echo "  ok   $p" || echo "  FAIL $p"
done

echo
echo "完成。LuCI 里选「服务 → 动态 DNS」（admin/services/ddns）即可，"
echo "与原生 OpenWrt 的 ddns-scripts 用法一致；浏览器强制刷新（Ctrl+F5）。"
