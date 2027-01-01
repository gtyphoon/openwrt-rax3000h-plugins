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
chk "HTTP 页面含平台健康卡片"     "uclient-fetch -qO- http://127.0.0.1/luci-static/resources/view/hwaccel/status.js 2>/dev/null | grep -q hw-platform-card"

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
chk "方法 setCpu 存在"     "echo \"\$UB\" | grep -q 'setCpu'"
chk "ACL read 含 getMetrics/getFlows" "grep -q getMetrics /usr/share/rpcd/acl.d/luci-app-hwaccel.json && grep -q getFlows /usr/share/rpcd/acl.d/luci-app-hwaccel.json"
chk "ACL write 含 setCpu"  "grep -q setCpu /usr/share/rpcd/acl.d/luci-app-hwaccel.json"
ST=$(ubus call luci.hwaccel getStatus 2>/dev/null)
chk "getStatus 返回数据"      "echo \"\$ST\" | grep -q available"
chk "getStatus available=true" "echo \"\$ST\" | grep -q '\"available\": *true'"
chk "getStatus 含模块状态"    "echo \"\$ST\" | grep -q '\"lrn\": *true'"
chk "getStatus 含 enable"     "echo \"\$ST\" | grep -q '\"enable\":'"
chk "getStatus 含 flow_stat"  "echo \"\$ST\" | grep -q '\"flow_stat\"'"
chk "getStatus 含 flow_counts" "echo \"\$ST\" | grep -q '\"flow_counts\"'"
chk "getStatus 含 pfe 计数"   "echo \"\$ST\" | grep -q '\"ifc_napt\"'"
chk "getStatus 含 acc_fail"   "echo \"\$ST\" | grep -q '\"check_cnt\"'"
chk "getStatus 含 cpufreq/thermal" "echo \"\$ST\" | grep -q '\"cpufreq\"' && echo \"\$ST\" | grep -q '\"thermal\"'"
chk "getStatus 含 libs/extras" "echo \"\$ST\" | grep -q '\"libs\"' && echo \"\$ST\" | grep -q '\"extras\"'"
chk "getStatus 含 wifitemp"    "echo \"\$ST\" | grep -q '\"wifitemp\"'"
chk "getStatus 含 flows 数组" "echo \"\$ST\" | grep -q '\"flows\": *\['"
MT=$(ubus call luci.hwaccel getMetrics 2>/dev/null)
chk "getMetrics 返回轻量指标" "echo \"\$MT\" | grep -q '\"netdev\"' && echo \"\$MT\" | grep -q '\"pie\"' && echo \"\$MT\" | grep -q '\"wan_iface\"'"
chk "getMetrics 含平台状态"   "echo \"\$MT\" | grep -q '\"cur_khz\"' && echo \"\$MT\" | grep -q '\"temp_mc\"' && echo \"\$MT\" | grep -q '\"extras\"'"
chk "getMetrics 含 WiFi 温度"  "echo \"\$MT\" | grep -q '\"wifitemp\"' && echo \"\$MT\" | grep -q '\"band24\"' && echo \"\$MT\" | grep -q '\"band5\"'"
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
chk "原厂扩展模块 hi_efuse"         "grep -q '^hi_efuse ' /proc/modules"
chk "原厂扩展模块 hi_kpmupwm"       "grep -q '^hi_kpmupwm ' /proc/modules"
chk "原厂扩展模块 pwm_regulator"     "grep -q '^pwm_regulator ' /proc/modules"
chk "原厂扩展模块 hi_clk_corrector"  "grep -q '^hi_clk_corrector ' /proc/modules"
chk "原厂扩展模块 hi_cpufreq"        "grep -q '^hi_cpufreq ' /proc/modules"
chk "原厂扩展模块 hi_kcfe_lrn_l3"    "grep -q '^hi_kcfe_lrn_l3 ' /proc/modules"
chk "原厂扩展模块 hi_kcfe_lrn_mc"    "grep -q '^hi_kcfe_lrn_mc ' /proc/modules"
chk "原厂扩展模块 hi_kcfe_mc_list"   "grep -q '^hi_kcfe_mc_list ' /proc/modules"
chk "原厂扩展模块 hi_kcfe_lrn_vxlan" "grep -q '^hi_kcfe_lrn_vxlan ' /proc/modules"
chk "原厂扩展模块 hi_khslink"        "grep -q '^hi_khslink ' /proc/modules"
chk "原厂扩展模块 hi_knet_cdev"      "grep -q '^hi_knet_cdev ' /proc/modules"
chk "原厂扩展模块 hi_tvsensor"       "grep -q '^hi_tvsensor ' /proc/modules"
chk "cpufreq scaling_cur_freq 可读"  "[ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq ]"
chk "cpufreq 当前频率合法"           "grep -qE '^[0-9]+$' /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq"
chk "cpufreq governor 可读"          "[ -n \"\$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null)\" ]"
chk "thermal_zone0 温度可读"         "grep -qE '^[0-9]+$' /sys/class/thermal/thermal_zone0/temp"
chk "cooling_device0 为 net-flow-car" "grep -q 'net-flow-car' /sys/class/thermal/cooling_device0/type"
chk "WiFi 2.4G get_temp 可读"        "iwpriv vap0 get_temp 2>/dev/null | grep -qE 'get_temp:-?[0-9]+'"
chk "WiFi 5G get_temp 可读"          "iwpriv vap8 get_temp 2>/dev/null | grep -qE 'get_temp:-?[0-9]+'"
chk "CFE 库含 l3_ipv4"               "grep -q '^\\[l3_ipv4\\]' /proc/hsan/cfe/lrn/dump_lib"
chk "CFE 库含 vxlan_flow"            "grep -q '^\\[vxlan_flow\\]' /proc/hsan/cfe/lrn/dump_lib"
chk "CFE 库含 mc_udp"                "grep -q '^\\[mc_udp\\]' /proc/hsan/cfe/lrn/dump_lib"
chk "扩展接口 L3/MC/VXLAN/HSLINK"    "[ -r /proc/hsan/cfe/l3/lrn_pkt_num ] && [ -r /proc/hsan/cfe/mc/mc_enable ] && [ -r /proc/hsan/cfe/vxlan/lrn_pkt_num ] && [ -r /proc/hsan/cfe/hslink/period ]"
chk "原厂调优 conntrack_max>=61000"  "[ \"\$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null)\" -ge 61000 ] 2>/dev/null"
chk "原厂调优 conntrack_checksum=0"  "[ \"\$(cat /proc/sys/net/netfilter/nf_conntrack_checksum 2>/dev/null)\" = 0 ]"
chk "原厂调优 udp_timeout=180"       "[ \"\$(cat /proc/sys/net/netfilter/nf_conntrack_udp_timeout 2>/dev/null)\" = 180 ]"
chk "原厂调优 tcp_established=86400"  "[ \"\$(cat /proc/sys/net/netfilter/nf_conntrack_tcp_timeout_established 2>/dev/null)\" = 86400 ]"
chk "原厂调优 rmem_max=1048576"      "[ \"\$(cat /proc/sys/net/core/rmem_max 2>/dev/null)\" = 1048576 ]"
chk "原厂调优 wmem_max=1048576"      "[ \"\$(cat /proc/sys/net/core/wmem_max 2>/dev/null)\" = 1048576 ]"
chk "原厂调优 queue schedule"        "grep -q 'port=4,pri=0,.*weight=10' /proc/hsan/lsw/queue/schedule"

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
C0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null)
CRES=$(ubus call luci.hwaccel setCpu "{\"freq_khz\":\"$C0\"}" 2>/dev/null)
chk "setCpu 返回 ok"    "echo \"\$CRES\" | grep -q '\"ok\": *true'"
chk "写后 CPU 频率不变" "[ \"\$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null)\" = \"$C0\" ]"

echo
echo "===== 6. 开机持久 ====="
chk "钩子 zzz-hwaccel-luci 存在" "[ -x /etc/uci-defaults/zzz-hwaccel-luci ]"
chk "钩子非零退出"               "grep -q 'exit 1' /etc/uci-defaults/zzz-hwaccel-luci"
chk "cron 兜底"                  "grep -qF '/plugins/hwaccel/hwaccel-boot.sh' /etc/crontabs/root"
chk "boot 调用 vendor-extra"     "grep -q 'vendor-extra.sh' /plugins/hwaccel/hwaccel-boot.sh"
chk "vendor-extra.sh 可执行"      "[ -x /plugins/hwaccel/vendor-extra.sh ]"
chk "ko/ 12 个原厂模块齐全"       "[ \"\$(ls /plugins/hwaccel/ko/*.ko 2>/dev/null | wc -l)\" -ge 12 ]"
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
