#!/bin/sh
# DDNS 注入只读自检。不改配置、不重启接口。
# 用法: python tools/rsh.py -f ddns/verify.sh

P=0; F=0
ok(){ P=$((P+1)); echo "  ok   $1"; }
no(){ F=$((F+1)); echo "  FAIL $1"; }
chk(){ if eval "$2" >/dev/null 2>&1; then ok "$1"; else no "$1"; fi; }
# 挂载是否真的生效：合并区必须就是目标路径当前内容
live(){ [ -d "$2" ] && [ "$1" -ef "$2" ]; }

echo "===== 1. 注入文件可见性 ====="
chk "usr/lib/ddns/functions"   "[ -f /usr/lib/ddns/dynamic_dns_functions.sh ]"
chk "usr/lib/ddns/updater"     "[ -f /usr/lib/ddns/dynamic_dns_updater.sh ]"
chk "usr/lib/ddns/lucihelper"  "[ -f /usr/lib/ddns/dynamic_dns_lucihelper.sh ]"
chk "中文翻译 lmo"             "[ -f /usr/lib/lua/luci/i18n/ddns.zh-cn.lmo ]"
chk "/usr/bin/ddns 可执行"     "[ -x /usr/bin/ddns ]"
chk "/usr/bin/resolveip 可执行" "[ -x /usr/bin/resolveip ]"
chk "/usr/share/ddns/version"  "[ -f /usr/share/ddns/version ]"
chk "服务定义 dynv6.com.json"  "[ -f /usr/share/ddns/default/dynv6.com.json ]"
chk "服务定义 duckdns.org.json" "[ -f /usr/share/ddns/default/duckdns.org.json ]"
N=$(ls /usr/share/ddns/default/*.json 2>/dev/null | wc -l)
chk "服务定义数量 = 67 (实际 $N)" "[ \"$N\" -eq 67 ]"
chk "菜单 json"                "[ -f /usr/share/luci/menu.d/luci-app-ddns.json ]"
chk "ACL json"                 "[ -f /usr/share/rpcd/acl.d/luci-app-ddns.json ]"
chk "rpcd ucode ddns.uc"       "[ -f /usr/share/rpcd/ucode/ddns.uc ]"
chk "前端 overview.js"         "[ -f /www/luci-static/resources/view/ddns/overview.js ]"
chk "状态页 include 70_ddns.js" "[ -f /www/luci-static/resources/view/status/include/70_ddns.js ]"

echo
echo "===== 2. 命令与脚本 ====="
V=$(/usr/bin/ddns -V 2>/dev/null)
chk "ddns -V => $V" "echo \"\$V\" | grep -q 'ddns-scripts 2.8.7'"
chk "resolveip -4 localhost" "[ \"\$(/usr/bin/resolveip -4 localhost 2>/dev/null | head -1)\" = 127.0.0.1 ]"
chk "resolveip -4 外网域名"   "[ -n \"\$(/usr/bin/resolveip -4 downloads.openwrt.org 2>/dev/null | head -1)\" ]"
chk "updater 语法正确"        "sh -n /usr/lib/ddns/dynamic_dns_updater.sh"
chk "functions 语法正确"      "sh -n /usr/lib/ddns/dynamic_dns_functions.sh"
chk "lucihelper 语法正确"     "sh -n /usr/lib/ddns/dynamic_dns_lucihelper.sh"

echo
echo "===== 3. rpcd 后端 luci.ddns ====="
chk "ubus 对象已注册" "ubus list | grep -qx luci.ddns"
ENV=$(ubus call luci.ddns get_env 2>/dev/null)
chk "get_env 返回数据" "echo \"\$ENV\" | grep -q has_ipv6"
chk "get_env has_ipv6=true" "echo \"\$ENV\" | grep -q '\"has_ipv6\": *true'"
chk "get_ddns_state 可调用" "ubus call luci.ddns get_ddns_state 2>/dev/null | grep -q _enabled"
chk "get_services_status 可调用" "ubus call luci.ddns get_services_status 2>/dev/null | grep -q '{'"

echo
echo "===== 4. /etc 与配置 ====="
chk "/etc/init.d/ddns 可执行" "[ -x /etc/init.d/ddns ]"
chk "开机 enable"             "[ -e /etc/rc.d/S95ddns ]"
chk "hotplug 95-ddns"         "[ -x /etc/hotplug.d/iface/95-ddns ]"
chk "/etc/config/ddns 存在"   "[ -f /etc/config/ddns ]"
chk "uci 读取 global"         "[ \"\$(uci -q get ddns.global.ddns_loglines)\" = 250 ]"
# 功能测试用的临时探针（ddns.probe 段 / ddns-probe*.txt / probe.log）不应残留；
# 用户自己启用的服务段在跑是正常的，不做“无进程”检查
chk "无测试探针残留"           "[ -z \"\$(uci -q get ddns.probe)\" ] && ! ls /www/luci-static/ddns-probe*.txt /var/log/ddns/probe.log >/dev/null 2>&1"

echo
echo "===== 5. LuCI 静态资源服务 ====="
chk "HTTP 取 overview.js"  "uclient-fetch -qO- http://127.0.0.1/luci-static/resources/view/ddns/overview.js 2>/dev/null | head -c 20 | grep -q ."
chk "HTTP 取 70_ddns.js"   "uclient-fetch -qO- http://127.0.0.1/luci-static/resources/view/status/include/70_ddns.js 2>/dev/null | head -c 20 | grep -q ."

echo
echo "===== 6. 开机持久 ====="
chk "钩子存在"       "[ -x /etc/uci-defaults/zz-ddns-luci ]"
chk "钩子非零退出"   "grep -q 'exit 1' /etc/uci-defaults/zz-ddns-luci"
chk "cron 兜底"      "grep -qF '/plugins/ddns/ddns-boot.sh' /etc/crontabs/root"
chk "配置在持久区"   "awk '\$5==\"/etc/config\" && \$9 ~ /mtd/' /proc/self/mountinfo | grep -q ."
chk "注入源在持久区" "awk '\$5==\"/plugins\" && \$9 ~ /mtd/' /proc/self/mountinfo | grep -q ."
chk "合并区已建立"   "[ -d /tmp/.ddns-luci/usrlib/ddns ] && [ -d /tmp/.ddns-luci/usrshare/ddns/default ]"

echo
echo "===== 7. 与 WireGuard / MaoFan 共存 ====="
chk "wg 菜单共存"   "[ -f /usr/share/luci/menu.d/luci-proto-wireguard.json ]"
chk "wg ACL 共存"   "[ -f /usr/share/rpcd/acl.d/luci-wireguard.json ]"
chk "wg 前端共存"   "[ -f /www/luci-static/resources/view/wireguard/status.js ]"
chk "wg 可执行共存" "[ -x /usr/bin/wg ] && [ -x /usr/bin/boringtun-cli ]"
chk "wg proto 生效" "live /lib/netifd/proto /tmp/.wg-luci/netifd"
chk "wg 菜单挂载生效" "grep -q 'admin/status/wireguard' /usr/share/luci/menu.d/luci-proto-wireguard.json"
chk "wg 视图挂载生效" "grep -q 'luci.wireguard' /www/luci-static/resources/view/wireguard/status.js"
chk "maofan 模板共存" "[ -f /usr/share/ucode/luci/template/themes/maofan/header.ut ]"
chk "maofan 菜单共存" "[ -f /usr/share/luci/menu.d/zzz-luci-app-maofan.json ]"
chk "maofan 静态共存" "[ -f /www/luci-static/maofan/cascade.css ]"
chk "maofan /usr/share 生效" "live /usr/share /tmp/.maofan-luci/usrshare"
chk "maofan /www 生效"       "live /www/luci-static /tmp/.maofan-luci/wwwstatic"

echo
echo "===== 8. 原始文件完整性 ====="
# 只查注入文件在不在不够：合并区若从残缺可见树复制，会弄丢原始文件。
# 这里对比只读底层原貌（/tmp/.ro-root）与当前可见树。
RO=/tmp/.ro-root
if [ ! -f "$RO/etc/openwrt_release" ]; then
	mkdir -p $RO 2>/dev/null
	mount --bind / $RO 2>/dev/null
fi
if [ -f "$RO/etc/openwrt_release" ]; then
	lost=0
	for d in /usr/lib /usr/bin /usr/share /www/luci-static; do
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
echo "===== 9. 空间 ====="
df -h /plugins /tmp | tail -2 | sed 's/^/    /'
echo "    合并区占用:"
du -sk /tmp/.ddns-luci 2>/dev/null | sed 's/^/      /'

echo
echo "===== 结果： $P 项通过 / $F 项失败 ====="
