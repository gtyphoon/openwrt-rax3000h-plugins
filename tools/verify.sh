#!/bin/sh
# RAX3000H 用户态 WireGuard —— 只读验收自检
# 用法： sh verify.sh                            （在路由器上）
#        python tools\rsh.py -f tools\verify.sh  （从电脑上）
# 全程只读，不改配置、不重启接口。

IF=wg0
BIN=/plugins/wg/bin
ok=0; bad=0
pass() { echo "  [ok]   $1"; ok=$((ok+1)); }
fail() { echo "  [FAIL] $1"; bad=$((bad+1)); }
chk()  { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (期望 $3，实得 $2)"; fi; }

echo "===== 1. bind mount 注入 ====="
# /proc/mounts 里 bind 的设备名是底层文件系统（tmpfs），认不出来源；
# 必须看 mountinfo 第 4 列的「文件系统内根路径」。
# 排除 //deleted：那是 umount -l 之后尚未释放的残留条目，已不生效，重启即消失。
# 同一路径被重复叠挂时（宽挂载盖住后由 boot 重建），mountinfo 会同时列出生效的上层
# 和已看不见的下层；按「每路径取最上层（最后一条）」统计真正生效的挂载数。
n=$(awk '$4 ~ /^\/\.wg-luci\// { top[$5] = ($4 !~ /\/\/deleted/) } END{c=0; for (p in top) if (top[p]) c++; print c}' /proc/self/mountinfo)
chk "7 处 bind mount" "$n" "7"
awk '$4 ~ /^\/\.wg-luci\// && $4 !~ /\/\/deleted/ {print "    " $4 " -> " $5}' /proc/self/mountinfo | sort -u
d=$(awk '$4 ~ /^\/\.wg-luci\/.*\/\/deleted/ {c++} END{print c+0}' /proc/self/mountinfo)
[ "$d" -gt 0 ] && echo "    （另有 $d 条惰性拆除残留，不生效，重启后消失）"

echo "===== 2. 原生路径就位 ====="
for f in /lib/netifd/proto/wireguard.sh \
         /www/luci-static/resources/protocol/wireguard.js \
         /www/luci-static/resources/view/wireguard/status.js \
         /usr/share/luci/menu.d/luci-proto-wireguard.json \
         /usr/share/rpcd/ucode/luci.wireguard \
         /usr/share/rpcd/acl.d/luci-wireguard.json \
         /usr/bin/wg \
         /usr/bin/wireguard_watchdog ; do
    if [ -e "$f" ]; then pass "$f"; else fail "$f 缺失"; fi
done
if wg --version >/dev/null 2>&1; then pass "wg 在 PATH 中可直接调用"; else fail "wg 不在 PATH"; fi

echo "===== 3. 开机恢复钩子 ====="
[ -f /etc/uci-defaults/zz-wg-luci ] && pass "uci-defaults 钩子保留" || fail "uci-defaults 钩子丢失"
grep -q 'wg-boot.sh' /etc/crontabs/root 2>/dev/null && pass "@reboot 兜底" || fail "@reboot 兜底缺失"

echo "===== 4. 二进制指纹 ====="
md5sum $BIN/wg $BIN/boringtun-cli 2>/dev/null | sed 's/^/    /'

echo "===== 5. 隧道地址与预热 ====="
# 刚装完时 netifd 要等 WAN 拿到地址、DNS 能解析 endpoint 才会完成 setup
# （日志可见 "Try again: <endpoint>"），实测约 7 秒。
# 注意：TUN 设备是 proto 一开始就建好的，光等 `ip link` 存在不够——
# 那时 peer 还没下发。必须等 netifd 报 up 且 peer 已配置。
w=0
while [ "$w" -lt 40 ]; do
    if ip link show "$IF" >/dev/null 2>&1 \
       && [ -n "$(wg show $IF peers 2>/dev/null)" ] \
       && ubus call network.interface.$IF status 2>/dev/null | grep -q '"up": true'; then
        break
    fi
    sleep 1
    w=$((w+1))
done
if [ -n "$(wg show $IF peers 2>/dev/null)" ]; then
    [ "$w" -gt 0 ] && echo "    等待接口就绪 ${w}s"
else
    fail "$IF 40 秒内未完成 setup（peer 未下发）"
fi
# 挂在上级主路由下时，对端网段不开 VPN 也 ping 通，
# 所以必须绑定只存在于 wg0 上的源地址来判定。
A4=$(uci -q get network.$IF.addresses | tr ' ' '\n' | grep -E '^[0-9]+\.' | head -1 | cut -d/ -f1)
A6=$(uci -q get network.$IF.addresses | tr ' ' '\n' | grep ':' | head -1 | cut -d/ -f1)
AI=$(uci -q get "network.@wireguard_${IF}[0].allowed_ips")
N4=$(printf '%s\n' $AI | grep -E '^[0-9]+\.' | head -1 | cut -d/ -f1)
N6=$(printf '%s\n' $AI | grep ':' | head -1 | cut -d/ -f1)
G4=$(echo "$N4" | sed 's/\.[0-9]*$/.1/')
# v6 网段地址形如 6:: ，网关直接补 1；不能用 s/:*$/:1/（会把 :: 吃掉变成 6:1）
case "$N6" in
    *:) G6="${N6}1" ;;
    *)  G6="$N6" ;;
esac
echo "    本机 $A4 / $A6   对端 $G4 / $G6"
# 刚装完/刚重启接口时隧道尚无握手，先打流量并等握手成立再判时间戳，
# 否则会把「还没握手」误报成「时间戳异常」。endpoint 域名解析可能还要重试几轮。
h=0
while [ "$h" -lt 15 ]; do
    HS0=$(wg show $IF latest-handshakes 2>/dev/null | awk '{print $2}')
    [ -n "$HS0" ] && [ "$HS0" != "0" ] && break
    [ "$h" = 0 ] && echo "    尚无握手，预热并等待"
    [ -n "$A4" ] && [ -n "$G4" ] && ping -I "$A4" -c 2 -W 2 "$G4" >/dev/null 2>&1
    sleep 1
    h=$((h+1))
done
[ "$h" -gt 0 ] && echo "    握手就绪耗时 ${h}s"

echo "===== 6. wg 命令行（噪声 / 重复 / 公钥 / 握手）====="
W=$(wg 2>&1)
chk "无关网卡噪声条数" "$(printf '%s\n' "$W" | grep -c 'Protocol not supported')" "0"
chk "接口只打印一次" "$(printf '%s\n' "$W" | grep -c '^interface:')" "1"
printf '%s\n' "$W" | grep -q 'public key:' && pass "显示接口公钥" || fail "公钥未显示"
printf '%s\n' "$W" | grep -q 'latest handshake:' && pass "有握手记录" || fail "无握手记录"
if printf '%s\n' "$W" | grep -E 'latest handshake:.*(years|months)' >/dev/null; then
    fail "握手时间仍是陈旧值"
else
    pass "握手时间正常"
fi

echo "===== 7. UAPI dump 格式 ====="
# 接口行: name private public port fwmark   → 公钥是 $3
# peer行: name public psk endpoint allowed handshake rx tx keepalive → 握手是 $6
D=$(wg show all dump 2>&1)
chk "dump 行数（接口1+peer1）" "$(printf '%s\n' "$D" | grep -c .)" "2"
PUB=$(printf '%s\n' "$D" | awk 'NR==1{print $3}')
if [ -n "$PUB" ] && [ "$PUB" != "(none)" ]; then pass "接口公钥已填"; else fail "接口公钥为 (none)"; fi
HS=$(printf '%s\n' "$D" | awk 'NR==2{print $6}')
NOW=$(date +%s)
if [ "$HS" -gt 1600000000 ] 2>/dev/null; then
    pass "握手为绝对 Unix 时间戳（距今 $((NOW-HS)) 秒）"
else
    fail "握手时间戳异常：$HS"
fi
RX=$(printf '%s\n' "$D" | awk 'NR==2{print $7}')
TX=$(printf '%s\n' "$D" | awk 'NR==2{print $8}')
echo "    收发：$RX / $TX"

echo "===== 8. LuCI rpcd 后端 ====="
U=$(ubus call luci getWireguardInstances 2>/dev/null || ubus call luci.wireguard getWgInstances 2>/dev/null)
if [ -n "$U" ]; then
    chk "实例数" "$(printf '%s' "$U" | grep -c '"name": "wg')" "1"
    printf '%s' "$U" | grep -E '"(name|public_key|latest_handshake)"' | head -6 | sed 's/^/    /'
else
    fail "rpcd 未返回实例"
fi

echo "===== 9. 隧道连通（源地址绑定）====="
if [ -n "$A4" ] && [ -n "$G4" ]; then
    ip route get "$G4" 2>/dev/null | grep -q "dev $IF" && pass "v4 路由走 $IF" || fail "v4 路由未走 $IF"
    ping -I "$A4" -c 3 -W 2 "$G4" >/dev/null 2>&1 && pass "v4 源绑定 ping 通" || fail "v4 源绑定 ping 不通"
fi
if [ -n "$A6" ] && [ -n "$G6" ]; then
    ping -I "$A6" -c 3 -W 2 "$G6" >/dev/null 2>&1 && pass "v6 源绑定 ping 通" || fail "v6 源绑定 ping 不通"
fi

echo "===== 10. LuCI 前端资源 ====="
for u in protocol/wireguard.js view/wireguard/status.js ; do
    wget -q -O /dev/null "http://127.0.0.1/luci-static/resources/$u" 2>/dev/null \
        && pass "$u" || fail "$u 取不到"
done

echo "===== 11. 原始文件完整性 ====="
# 只查「自己注入的文件在不在」是不够的：合并区若从残缺的可见树复制，
# 会把原始 LuCI 文件弄丢（实测丢过 87 个，登录直接 404），而注入项却全绿。
# 这里对 / 做非递归 bind 取只读底层原貌，逐目录比对原始文件是否仍在。
RO=/tmp/.ro-root
mkdir -p $RO 2>/dev/null
grep -qs " $RO " /proc/mounts || mount --bind / $RO 2>/dev/null
if [ -f "$RO/etc/openwrt_release" ]; then
    lost=0
    for d in /lib/netifd/proto /www/luci-static/resources/protocol \
             /www/luci-static/resources/view /usr/share/luci/menu.d \
             /usr/share/rpcd/ucode /usr/share/rpcd/acl.d /usr/bin
    do
        for f in $(ls -1 "$RO$d" 2>/dev/null); do
            [ -e "$d/$f" ] || { lost=$((lost+1)); echo "    丢失 $d/$f"; }
        done
    done
    chk "底层原始文件无丢失" "$lost" "0"
else
    fail "无法建立只读底层视图，跳过完整性比对"
fi

echo "===== 12. 空间 ====="
df -h /plugins /tmp | sed 's/^/    /'

echo
echo "===== 结果： $ok 项通过 / $bad 项失败 ====="
[ "$bad" = 0 ]