#!/bin/sh
# /plugins/hwaccel/install.sh
#
# 安装硬件加速 LuCI 页面（实时驾驶舱 + 原厂扩展能力）。
# 基础转发模块由原厂 init（/usr/sbin/rax-network wired-modules）加载；
# 调频/温控/L3/组播/VXLAN/HSLINK 扩展模块由 vendor-extra.sh 从
# /plugins/hwaccel/ko 加载（模块文件需用户从自己的原厂固件提取，仓库不随附）。
# 本安装不改 /etc/config/network。重复执行安全。

D=/plugins/hwaccel
HOOK=/etc/uci-defaults/zzz-hwaccel-luci

echo "== 1/5 检查文件 =="
miss=0
for f in \
	"$D/hwaccel-boot.sh" \
	"$D/vendor-extra.sh" \
	"$D/install.sh" \
	"$D/uninstall.sh" \
	"$D/inject/luci-menu/luci-app-hwaccel.json" \
	"$D/inject/www-view-dir/hwaccel/status.js" \
	"$D/inject/www-view-dir/status/include/75_hwaccel.js" \
	"$D/inject/rpcd-ucode/luci.hwaccel" \
	"$D/inject/rpcd-acl/luci-app-hwaccel.json"
do
	if [ -e "$f" ]; then
		echo "  ok   ${f#$D/}"
	else
		echo "  MISS ${f#$D/}"
		miss=1
	fi
done
[ "$miss" = 0 ] || { echo "文件不全，中止"; exit 1; }
ko_n=0
[ -d "$D/ko" ] && ko_n=$(ls "$D/ko"/*.ko 2>/dev/null | wc -l | tr -d ' ')
if [ "$ko_n" -gt 0 ]; then
	echo "  ok   ko/ ($ko_n 个原厂模块)"
else
	echo "  WARN ko/ 为空：页面与基础加速可用，CPU 调频/温控/L3/组播/VXLAN/HSLINK 跳过"
fi

echo
echo "== 2/5 授权 =="
chmod +x "$D/install.sh" "$D/uninstall.sh" "$D/hwaccel-boot.sh" "$D/vendor-extra.sh" "$D/verify.sh" 2>/dev/null
echo "  done"

echo
echo "== 3/5 注册开机注入 =="
# /etc 是 tmpfs，重启即空；/etc/uci-defaults 在 jffs2 持久分区。
# 文件名 zzz- 保证排在 ddns / maofan / wg 之后（宽挂载在前，窄挂载在后）。
# 故意 exit 1，让 uci_apply_defaults 不删除钩子，每次开机都执行。
cat > "$HOOK" <<'EOF'
#!/bin/sh
# 硬件加速 LuCI 注入钩子。非零退出以永久保留，每次开机在其它注入之后执行。
[ -x /plugins/hwaccel/hwaccel-boot.sh ] && /plugins/hwaccel/hwaccel-boot.sh >/dev/null 2>&1
exit 1
EOF
chmod +x "$HOOK"
echo "  已写入 $HOOK（非零退出，永久保留）"

# 兜底：万一钩子被清掉，cron 在开机后再补一次（幂等）
mkdir -p /etc/crontabs
if ! grep -qF "$D/hwaccel-boot.sh" /etc/crontabs/root 2>/dev/null; then
	echo "@reboot $D/hwaccel-boot.sh >/dev/null 2>&1" >> /etc/crontabs/root
	echo "  已写入 @reboot 兜底"
fi
/etc/init.d/cron restart >/dev/null 2>&1

echo
echo "== 4/5 立即注入 =="
HWACCEL_SKIP_VENDOR=1 "$D/hwaccel-boot.sh"
echo "  加载原厂扩展模块 / 调优:"
"$D/vendor-extra.sh" >/tmp/hwaccel-vendor.log 2>&1
sed 's/^/    /' /tmp/hwaccel-vendor.log 2>/dev/null

echo
echo "== 5/5 重载服务 =="
/etc/init.d/rpcd restart >/dev/null 2>&1
echo "  rpcd 已重启"
/etc/init.d/uhttpd restart >/dev/null 2>&1
echo "  uhttpd 已重启"
sleep 2

echo
echo "== 结果 =="
for p in /usr/share/luci/menu.d/luci-app-hwaccel.json \
         /www/luci-static/resources/view/hwaccel/status.js \
         /www/luci-static/resources/view/status/include/75_hwaccel.js \
         /usr/share/rpcd/ucode/luci.hwaccel \
         /usr/share/rpcd/acl.d/luci-app-hwaccel.json
do
	[ -e "$p" ] && echo "  ok   $p" || echo "  FAIL $p"
done

echo
echo "  硬件加速接口:"
if [ -r /proc/hsan/cfe/lrn/enable ]; then
	echo "    lrn enable=$(cat /proc/hsan/cfe/lrn/enable) age_en=$(cat /proc/hsan/cfe/lrn/age_en) lrn_pkt_num=$(cat /proc/hsan/cfe/l4/lrn_pkt_num)"
else
	echo "    未检测到 /proc/hsan/cfe/lrn/enable（非海思平台？）"
fi
echo "  ubus 注册:"
ubus list 2>/dev/null | grep -x luci.hwaccel | sed 's/^/    /'
echo "  原厂扩展能力:"
if [ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq ]; then
	echo "    CPU $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null) $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null) kHz"
fi
if [ -r /sys/class/thermal/thermal_zone0/temp ]; then
	echo "    SoC 温度 $(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null) m°C"
fi
if [ -r /proc/hsan/cfe/lrn/dump_lib ]; then
	echo "    CFE 库 $(grep -o '^\[[^]]*\]' /proc/hsan/cfe/lrn/dump_lib 2>/dev/null | tr '\n' ' ')"
fi
echo
echo "完成。浏览器打开 http://192.168.77.1 -> 状态 -> 硬件加速"
