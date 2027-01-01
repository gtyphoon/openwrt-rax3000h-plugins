#!/bin/sh
# MaoFan 主题只读自检。不改配置、不重启接口。
# 用法: python tools/rsh.py -f maofan/verify.sh

P=0; F=0
ok(){ P=$((P+1)); echo "  ok   $1"; }
no(){ F=$((F+1)); echo "  FAIL $1"; }
chk(){ if eval "$2" >/dev/null 2>&1; then ok "$1"; else no "$1"; fi; }
# 挂载是否真的生效：合并区必须就是目标路径当前内容
live(){ [ -d "$2" ] && [ "$1" -ef "$2" ]; }

echo "===== 1. 注入挂载生效性 ====="
chk "/usr/libexec"     "live /usr/libexec     /tmp/.maofan-luci/usrlibexec"
chk "/usr/share"       "live /usr/share       /tmp/.maofan-luci/usrshare"
chk "/www/luci-static" "live /www/luci-static /tmp/.maofan-luci/wwwstatic"

echo
echo "===== 2. 主题与仪表盘文件 ====="
chk "themes/maofan/header.ut"  "[ -f /usr/share/ucode/luci/template/themes/maofan/header.ut ]"
chk "themes/maofan/footer.ut"  "[ -f /usr/share/ucode/luci/template/themes/maofan/footer.ut ]"
chk "themes/maofan/sysauth.ut" "[ -f /usr/share/ucode/luci/template/themes/maofan/sysauth.ut ]"
chk "静态 cascade.css"          "[ -f /www/luci-static/maofan/cascade.css ]"
chk "登录 login.css"            "[ -f /www/luci-static/maofan/login.css ]"
chk "登录壁纸本地缓存逻辑"      "grep -q 'wallpapers-cache' /usr/share/ucode/luci/template/themes/maofan/sysauth.ut"
chk "maofan 数据目录持久化"      "[ /etc/maofan -ef /plugins/maofan/etc ]"
chk "theme.js"                  "[ -f /www/luci-static/maofan/theme.js ]"
chk "menu-maofan.js"            "[ -f /www/luci-static/resources/menu-maofan.js ]"
chk "仪表盘 dashboard.js"       "[ -f /www/luci-static/resources/maofan/dashboard.js ]"
chk "视图 overview.js"          "[ -f /www/luci-static/resources/view/maofan/overview.js ]"
chk "菜单 json"                 "[ -f /usr/share/luci/menu.d/zzz-luci-app-maofan.json ]"
chk "ACL json"                  "[ -f /usr/share/rpcd/acl.d/luci-app-maofan.json ]"
chk "rpcd 执行插件可执行"       "[ -x /usr/libexec/rpcd/maofan ]"
chk "采集脚本 collector.uc"     "[ -f /usr/share/maofan/collector.uc ]"

echo
echo "===== 3. 原主题未被破坏 ====="
chk "bootstrap 模板仍在" "[ -f /usr/share/ucode/luci/template/themes/bootstrap/header.ut ]"
chk "bootstrap 静态仍在" "[ -f /www/luci-static/bootstrap/cascade.css ]"
chk "LuCI 核心 luci.js"  "[ -f /www/luci-static/resources/luci.js ]"

echo
echo "===== 4. 后端 ====="
chk "ubus 注册 maofan" "ubus list | grep -qx maofan"
SNAP=$(ubus call maofan snapshot 2>/dev/null)
if [ -n "$SNAP" ] && echo "$SNAP" | grep -q '"board"'; then
	ok "snapshot 返回真实数据 ($(echo "$SNAP" | wc -c) 字节)"
else
	no "snapshot 无有效数据"
fi
chk "snapshot 含本机型号" "echo \"\$SNAP\" | grep -q RAX3000H"
chk "snapshot 含 WiFi 温度" "echo \"\$SNAP\" | tr -d ' \t\n' | grep -q '\"wifi\":[0-9]'"

echo
echo "===== 5. 采集器 ====="
chk "init.d 存在"   "[ -x /etc/init.d/maofan-collector ]"
chk "开机 enable"   "[ -e /etc/rc.d/S95maofan-collector ]"
chk "进程在跑"      "ps | grep -q '[c]ollector.uc'"
chk "conntrack 计数已开" "[ \"\$(cat /proc/sys/net/netfilter/nf_conntrack_acct)\" = 1 ]"

echo
echo "===== 6. 主题启用与静态服务 ====="
chk "当前主题 = maofan" "[ \"\$(uci get luci.main.mediaurlbase)\" = /luci-static/maofan ]"
chk "主题已注册"        "[ \"\$(uci -q get luci.themes.Maofan)\" = /luci-static/maofan ]"
chk "HTTP 取 cascade.css" "uclient-fetch -qO- http://127.0.0.1/luci-static/maofan/cascade.css | head -c 20 | grep -q ."
chk "HTTP 取 dashboard.js" "uclient-fetch -qO- http://127.0.0.1/luci-static/resources/maofan/dashboard.js | head -c 20 | grep -q ."
# 注：本机 uclient-fetch 取 CGI 页面返回空，登录页与仪表盘渲染需在电脑浏览器侧确认

echo
echo "===== 7. 开机持久 ====="
chk "钩子存在"       "[ -x /etc/uci-defaults/zz-maofan-luci ]"
chk "钩子非零退出"   "grep -q 'exit 1' /etc/uci-defaults/zz-maofan-luci"
chk "cron 兜底"      "grep -qF '/plugins/maofan/maofan-boot.sh' /etc/crontabs/root"
chk "配置在持久区"   "awk '\$5==\"/etc/config\" && \$9 ~ /mtd/' /proc/self/mountinfo | grep -q ."
chk "注入源在持久区" "awk '\$5==\"/plugins\" && \$9 ~ /mtd/' /proc/self/mountinfo | grep -q ."

echo
echo "===== 8. 本机适配 ====="
chk "NAT 检测已关（无可用 stun 二进制）" "[ \"\$(uci -q get maofan.main.auto_nat)\" = 0 ]"
chk "在线更新检查已关（装不了包）"       "[ \"\$(uci -q get maofan.main.update_check)\" = 0 ]"
chk "snapshot 覆盖已生效（存储看 /plugins）" "grep -q 'RAX3000H: 根是只读' /usr/share/maofan/snapshot.uc"
ST=$(echo "$SNAP" | jsonfilter -e '@.storage.btotal' 2>/dev/null)
PL=$(df -k /plugins 2>/dev/null | awk 'NR==2 {print $2}')
chk "仪表盘存储 = /plugins（btotal $ST / $PL）" "[ -n \"\$ST\" ] && [ \"\$ST\" = \"\$PL\" ]"

echo
echo "===== 9. 与 WireGuard 共存 ====="
if [ -x /plugins/wg/wg-boot.sh ]; then
	chk "wg 菜单共存" "[ -f /usr/share/luci/menu.d/luci-proto-wireguard.json ]"
	chk "wg ACL 共存" "[ -f /usr/share/rpcd/acl.d/luci-wireguard.json ]"
	chk "wg 前端共存" "[ -f /www/luci-static/resources/view/wireguard/status.js ]"
	chk "wg proto 生效" "live /lib/netifd/proto /tmp/.wg-luci/netifd"
	chk "wg 菜单挂载生效" "grep -q 'admin/status/wireguard' /usr/share/luci/menu.d/luci-proto-wireguard.json"
	chk "wg 视图挂载生效" "grep -q 'luci.wireguard' /www/luci-static/resources/view/wireguard/status.js"
else
	echo "  （未安装 WireGuard，跳过）"
fi

echo
echo "===== 10. 原始文件完整性 ====="
# 只查注入文件在不在不够：合并区若从残缺可见树复制，会弄丢原始 LuCI 文件
# （实测丢过 87 个，登录 404），而注入项全绿。这里比对只读底层原貌。
RO=/tmp/.ro-root
mkdir -p $RO 2>/dev/null
grep -qs " $RO " /proc/mounts || mount --bind / $RO 2>/dev/null
if [ -f "$RO/etc/openwrt_release" ]; then
	lost=0
	for d in /usr/share /www/luci-static /usr/libexec; do
		( cd "$RO$d" && find . -type f 2>/dev/null | sort ) > /tmp/.mf-a.txt
		( cd "$d"    && find . -type f 2>/dev/null | sort ) > /tmp/.mf-b.txt
		n=$(grep -vxF -f /tmp/.mf-b.txt /tmp/.mf-a.txt | grep -c .)
		if [ "$n" -gt 0 ]; then
			lost=$((lost+n))
			echo "    $d 丢失 $n 个:"
			grep -vxF -f /tmp/.mf-b.txt /tmp/.mf-a.txt | head -5 | sed 's/^/      /'
		fi
	done
	rm -f /tmp/.mf-a.txt /tmp/.mf-b.txt
	chk "底层原始文件无丢失" "[ $lost -eq 0 ]"
else
	no "无法建立只读底层视图"
fi

echo
echo "===== 11. 空间 ====="
df -h /plugins /tmp | tail -2 | sed 's/^/    /'

echo
echo "===== 结果： $P 项通过 / $F 项失败 ====="