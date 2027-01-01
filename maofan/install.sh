#!/bin/sh
# /plugins/maofan/install.sh
#
# 一次性安装 MaoFan 主题 + 仪表盘。重复执行安全。
# 装完在 LuCI「系统 → 语言和界面」里可切回 Bootstrap。

D=/plugins/maofan
HOOK=/etc/uci-defaults/zz-maofan-luci

echo "== 1/6 检查文件 =="
miss=0
for f in \
	"$D/maofan-boot.sh" \
	"$D/inject/usr/share/maofan/snapshot.uc" \
	"$D/inject/usr/share/ucode/luci/template/themes/maofan/header.ut" \
	"$D/inject/usr/share/luci/menu.d/zzz-luci-app-maofan.json" \
	"$D/inject/usr/share/rpcd/acl.d/luci-app-maofan.json" \
	"$D/inject/usr/libexec/rpcd/maofan" \
	"$D/inject/www/luci-static/maofan/cascade.css" \
	"$D/inject/www/luci-static/resources/maofan/dashboard.js" \
	"$D/inject/www/luci-static/resources/view/maofan/overview.js" \
	"$D/inject/etc/init.d/maofan-collector"
do
	if [ -e "$f" ]; then echo "  ok   ${f#$D/}"; else echo "  MISS ${f#$D/}"; miss=1; fi
done
[ "$miss" = 0 ] || { echo "文件不全，中止"; exit 1; }

echo
echo "== 2/6 授权 =="
chmod +x "$D"/*.sh 2>/dev/null
chmod +x "$D/inject/usr/libexec/maofan-run" \
         "$D/inject/usr/libexec/maofan-upgrade.sh" \
         "$D/inject/usr/libexec/rpcd/maofan" \
         "$D/inject/etc/init.d/maofan-collector" 2>/dev/null
echo "  done"

echo
echo "== 3/6 注册开机注入 =="
# 名字以 zz-maofan 开头，字典序早于 zz-wg-luci，
# 保证开机时「宽目录」先挂、WireGuard 的「窄目录」后挂。
# 故意 exit 1，使 boot 的 uci_apply_defaults 不删除本文件。
cat > "$HOOK" <<'EOF'
#!/bin/sh
[ -x /plugins/maofan/maofan-boot.sh ] && /plugins/maofan/maofan-boot.sh >/dev/null 2>&1
exit 1
EOF
chmod +x "$HOOK"
echo "  已写入 $HOOK（非零退出，永久保留）"

mkdir -p /etc/crontabs
if ! grep -qF "$D/maofan-boot.sh" /etc/crontabs/root 2>/dev/null; then
	echo "@reboot $D/maofan-boot.sh >/dev/null 2>&1" >> /etc/crontabs/root
	echo "  已写入 @reboot 兜底"
fi
/etc/init.d/cron restart >/dev/null 2>&1

echo
echo "== 4/6 立即注入 =="
"$D/maofan-boot.sh"

echo
echo "== 5/6 本机适配 =="
# 注册主题（上游 uci-defaults 的内容）
uci -q set luci.themes.Maofan=/luci-static/maofan
# NAT 检测需要额外的 armv7 原生 stun 二进制，本机 soft-float 无 VFP，不安装
uci -q set maofan.main.auto_nat='0'
# Web 在线升级走 opkg/apk，本机装不了包，关掉更新检查
uci -q set maofan.main.update_check='0'
uci commit maofan
uci commit luci
echo "  已注册主题；关闭 NAT 检测与在线更新检查"

echo
echo "== 6/6 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
echo "  rpcd 已重启"
/etc/init.d/uhttpd restart >/dev/null 2>&1
echo "  uhttpd 已重启"
/etc/init.d/maofan-collector start >/dev/null 2>&1
sleep 2
echo "  采集器: $(pidof ucode >/dev/null 2>&1 && echo 运行中 || echo 未运行)"

echo
echo "== 结果 =="
for p in /usr/share/maofan/snapshot.uc \
         /usr/share/ucode/luci/template/themes/maofan/header.ut \
         /usr/share/luci/menu.d/zzz-luci-app-maofan.json \
         /usr/share/rpcd/acl.d/luci-app-maofan.json \
         /usr/libexec/rpcd/maofan \
         /www/luci-static/maofan/cascade.css \
         /www/luci-static/resources/maofan/dashboard.js \
         /www/luci-static/resources/view/maofan/overview.js \
         /etc/init.d/maofan-collector
do
	[ -e "$p" ] && echo "  ok   $p" || echo "  FAIL $p"
done

echo
echo "  切换主题:"
uci set luci.main.mediaurlbase='/luci-static/maofan'
uci commit luci
rm -f /tmp/luci-indexcache* 2>/dev/null
echo "    当前 = $(uci get luci.main.mediaurlbase)"
echo
echo "完成。浏览器强制刷新（Ctrl+F5）后即是 MaoFan 界面。"
echo "切回原主题: uci set luci.main.mediaurlbase='/luci-static/bootstrap'; uci commit luci"