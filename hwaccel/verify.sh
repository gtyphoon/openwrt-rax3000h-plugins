#!/bin/sh
# 硬件加速 LuCI 页面只读自检（仅做一次幂等的 setConfig 回写当前值验证写通道）。
# 用法: python tools/rsh.py -f hwaccel/verify.sh

P=0; F=0
ok(){ P=$((P+1)); echo "  ok   $1"; }
no(){ F=$((F+1)); echo "  FAIL $1"; }
chk(){ if eval "$2" >/dev/null 2>&1; then ok "$1"; else no "$1"; fi; }
live(){ [ -d "$2" ] && [ "$1" -ef "$2" ]; }

echo "===== 1. 注入文件可见性 ====="
chk "菜单 luci-app-hwaccel.json"  "[ -f /usr/share/luci/menu.d/luci-app-hwaccel.json ]"
chk "ACL luci-app-hwaccel.json"   "[ -f /usr/share/rpcd/acl.d/luci-app-hwaccel.json ]"
chk "rpcd ucode luci.hwaccel"     "[ -f /usr/share/rpcd/ucode/luci.hwaccel ]"
chk "前端 view hwaccel/status.js" "[ -f /www/luci-static/resources/view/hwaccel/status.js ]"
chk "概览 include 75_hwaccel.js"  "[ -f /www/luci-static/resources/view/status/include/75_hwaccel.js ]"
chk "持久区注入源存在"             "[ -f /plugins/hwaccel/inject/rpcd-ucode/luci.hwaccel ]"
chk "菜单 action 指向 hwaccel/status" "[ \"\$(jsonfilter -i /usr/share/luci/menu.d/luci-app-hwaccel.json -e '@[\"admin/status/hwaccel\"].action.path' 2>/dev/null)\" = hwaccel/status ]"
chk "菜单依赖 ACL luci-app-hwaccel"   "jsonfilter -i /usr/share/luci/menu.d/luci-app-hwaccel.json -e '@[\"admin/status/hwaccel\"].depends.acl' 2>/dev/null | grep -q luci-app-hwaccel"

echo
echo "===== 2. HTTP 静态资源 ====="
chk "HTTP 取 hwaccel/status.js" "uclient-fetch -qO- http://127.0.0.1/luci-static/resources/view/hwaccel/status.js 2>/dev/null | grep -q luci.hwaccel"
chk "HTTP 取 75_hwaccel.js"     "uclient-fetch -qO- http://127.0.0.1/luci-static/resources/view/status/include/75_hwaccel.js 2>/dev/null | grep -q luci.hwaccel"

echo
echo "===== 3. rpcd 后端 luci.hwaccel ====="
chk "ubus 对象已注册" "ubus list | grep -qx luci.hwaccel"
UB=$(ubus -v list luci.hwaccel 2>/dev/null)
chk "方法 getStatus 存在"  "echo \"\$UB\" | grep -q 'getStatus'"
chk "方法 getMetrics 存在" "echo \"\$UB\" | grep -q 'getMetrics'"
chk "方法 getFlows 存在"   "echo \"\$UB\" | grep -q 'getFlows'"
chk "方法 setConfig 存在"  "echo \"\$UB\" | grep -q 'setConfig'"
chk "方法 flush 存在"      "echo \"\$UB\" | grep -q '\"flush\"'"
chk "方法 clearFail 存在"  "echo \"\$UB\" | grep -q 'clearFail'"
chk "ACL read 含 getMetrics/getFlows" "grep -q getMetrics /usr/share/rpcd/acl.d/luci-app-hwaccel.json && grep -q getFlows /usr/share/rpcd/acl.d/luci-app-hwaccel.json"
ST=$(ubus call luci.hwaccel getStatus 2>/dev/null)
chk "getStatus 返回数据"      "echo \"\$ST\" | grep -q available"
chk "getStatus available=true" "echo \"\$ST\" | grep -q '\"available\": *true'"
chk "getStatus 含模块状态"    "echo \"\$ST\" | grep -q '\"lrn\": *true'"
chk "getStatus 含 enable"     "echo \"\$ST\" | grep -q '\"enable\":'"
chk "getStatus 含 flow_stat"  "echo \"\$ST\" | grep -q '\"flow_stat\"'"
chk "getStatus 含 flow_counts" "echo \"\$ST\" | grep -q '\"flow_counts\"'"
chk "getStatus 含 pfe 计数"   "echo \"\$ST\" | grep -q '\"ifc_napt\"'"
chk "getStatus 含 acc_fail"   "echo \"\$ST\" | grep -q '\"check_cnt\"'"
chk "getStatus 含 flows 数组" "echo \"\$ST\" | grep -q '\"flows\": *\['"
MT=$(ubus call luci.hwaccel getMetrics 2>/dev/null)
chk "getMetrics 返回轻量指标" "echo \"\$MT\" | grep -q '\"netdev\"' && echo \"\$MT\" | grep -q '\"pie\"' && echo \"\$MT\" | grep -q '\"wan_iface\"'"
chk "getMetrics 不含 flows 数组" "! echo \"\$MT\" | grep -q '\"flows\": *\['"
FL=$(ubus call luci.hwaccel getFlows 2>/dev/null)
chk "getFlows 返回流数组" "echo \"\$FL\" | grep -q '\"flows\": *\[' && echo \"\$FL\" | grep -q '\"flow_counts\"'"

echo
echo "===== 4. 海思硬件加速接口与驱动 ====="
chk "驱动 hi_kcfe_lrn 已加载"    "grep -q '^hi_kcfe_lrn ' /proc/modules"
chk "驱动 hi_kcfe_lrn_l4 已加载" "grep -q '^hi_kcfe_lrn_l4 ' /proc/modules"
chk "驱动 hi_lsw_pfe 已加载"     "grep -q '^hi_lsw_pfe ' /proc/modules"
chk "驱动 hi_lsw_dp 已加载"      "grep -q '^hi_lsw_dp ' /proc/modules"
chk "/proc/hsan/cfe/lrn/enable 可读" "[ -r /proc/hsan/cfe/lrn/enable ]"
chk "enable 为 0/1"              "[ \"\$(cat /proc/hsan/cfe/lrn/enable 2>/dev/null)\" = 0 ] || [ \"\$(cat /proc/hsan/cfe/lrn/enable 2>/dev/null)\" = 1 ]"
chk "age_en 为 0/1"              "[ \"\$(cat /proc/hsan/cfe/lrn/age_en 2>/dev/null)\" = 0 ] || [ \"\$(cat /proc/hsan/cfe/lrn/age_en 2>/dev/null)\" = 1 ]"
chk "lrn_pkt_num 为数字"          "[ -n \"\$(cat /proc/hsan/cfe/l4/lrn_pkt_num 2>/dev/null | grep -E '^[0-9]+$')\" ]"
chk "lrn_flush 接口存在"          "[ -w /proc/hsan/cfe/lrn/lrn_flush ]"
chk "acc_fail_dump 可读"          "[ \"\$(cat /proc/hsan/cfe/l4/acc_fail_dump 2>/dev/null | head -1 | grep -c check_cnt)\" = 1 ]"
chk "pfe 计数含 ifc_napt"         "grep -q 'ifc_napt=' /proc/hsan/lsw/pfe/cnt"
chk "CFE 流表头含 total/alloc/peak" "head -1 /proc/hsan/cfe/table/flow | grep -qE 'total=[0-9]+,alloc=[0-9]+,peak=[0-9]+'"

echo
echo "===== 5. 控制写通道（回写当前值，不改状态） ====="
E0=$(cat /proc/hsan/cfe/lrn/enable 2>/dev/null)
A0=$(cat /proc/hsan/cfe/lrn/age_en 2>/dev/null)
T0=$(cat /proc/hsan/cfe/l4/lrn_pkt_num 2>/dev/null)
RES=$(ubus call luci.hwaccel setConfig "{\"enable\":\"$E0\",\"age_en\":\"$A0\",\"lrn_pkt_num\":\"$T0\"}" 2>/dev/null)
chk "setConfig 返回 ok" "echo \"\$RES\" | grep -q '\"ok\": *true'"
chk "写后 enable 不变"  "[ \"\$(cat /proc/hsan/cfe/lrn/enable 2>/dev/null)\" = \"$E0\" ]"
chk "写后 age_en 不变"  "[ \"\$(cat /proc/hsan/cfe/lrn/age_en 2>/dev/null)\" = \"$A0\" ]"
chk "写后 lrn_pkt_num 不变" "[ \"\$(cat /proc/hsan/cfe/l4/lrn_pkt_num 2>/dev/null)\" = \"$T0\" ]"

echo
echo "===== 6. 开机持久 ====="
chk "钩子 zzz-hwaccel-luci 存在" "[ -x /etc/uci-defaults/zzz-hwaccel-luci ]"
chk "钩子非零退出"               "grep -q 'exit 1' /etc/uci-defaults/zzz-hwaccel-luci"
chk "cron 兜底"                  "grep -qF '/plugins/hwaccel/hwaccel-boot.sh' /etc/crontabs/root"
chk "合并区已建立"               "[ -d /tmp/.hwaccel-luci/menu ] && [ -d /tmp/.hwaccel-luci/view ] && [ -d /tmp/.hwaccel-luci/ucode ] && [ -d /tmp/.hwaccel-luci/acl ]"
chk "menu 挂载生效"              "live /usr/share/luci/menu.d /tmp/.hwaccel-luci/menu"
chk "view 挂载生效"              "live /www/luci-static/resources/view /tmp/.hwaccel-luci/view"
chk "ucode 挂载生效"             "live /usr/share/rpcd/ucode /tmp/.hwaccel-luci/ucode"
chk "acl 挂载生效"               "live /usr/share/rpcd/acl.d /tmp/.hwaccel-luci/acl"

echo
echo "===== 7. 与其它插件共存 ====="
chk "wg 菜单共存"    "[ -f /usr/share/luci/menu.d/luci-proto-wireguard.json ]"
chk "wg ACL 共存"    "[ -f /usr/share/rpcd/acl.d/luci-wireguard.json ]"
chk "wg 前端共存"    "[ -f /www/luci-static/resources/view/wireguard/status.js ]"
chk "ddns 菜单共存"  "[ -f /usr/share/luci/menu.d/luci-app-ddns.json ]"
chk "ddns 前端共存"  "[ -f /www/luci-static/resources/view/ddns/overview.js ]"
chk "ddns 状态 include 共存" "[ -f /www/luci-static/resources/view/status/include/70_ddns.js ]"
chk "maofan ACL 共存" "[ -f /usr/share/rpcd/acl.d/luci-app-maofan.json ]"
chk "无 //deleted 残留" "[ -z \"\$(awk '\$4 ~ /\\/\\/deleted$/ {print \$5}' /proc/self/mountinfo)\" ]"

echo
echo "===== 8. 空间 ====="
df -h /plugins /tmp | tail -2 | sed 's/^/    /'
echo "    合并区占用:"
du -sk /tmp/.hwaccel-luci 2>/dev/null | sed 's/^/      /'

echo
echo "===== 结果： $P 项通过 / $F 项失败 ====="
