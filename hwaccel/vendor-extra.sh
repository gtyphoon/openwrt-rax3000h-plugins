#!/bin/sh
# /plugins/hwaccel/vendor-extra.sh
#
# 加载原厂扩展内核模块并应用原厂 CPU 调频 / 网络调优。
# 模块文件放在 /plugins/hwaccel/ko/（由用户从自己的原厂固件提取，仓库不随附）；
# 内置本插件的固件会在安装时提取到 /plugins/openwrt/vendor/hwaccel-ko，
# 开机时由 stage_ko 自动补齐到 /plugins/hwaccel/ko。
# 本脚本幂等：已加载的模块跳过，参数可重复写入；由 hwaccel-boot.sh 开机调用。
# 基础转发模块（hi_kcfe_lrn 等）由 /usr/bin/rax-network wired-modules 加载，
# 开机时可能晚于 uci-defaults，因此等待最多 60 秒；未就绪则放弃，不影响页面注入。

ROOT=/plugins/hwaccel
KO=$ROOT/ko
LOCK=/tmp/hwaccel-vendor.lock
ERR=/tmp/.hwaccel-vendor.err

log() { echo "[$(date '+%H:%M:%S')] $*"; }

# 12 个扩展模块按原厂 /etc/rc.d/luofu 的依赖顺序加载
MODULES="hi_efuse hi_kpmupwm pwm-regulator hi_clk_corrector hi_cpufreq \
hi_kcfe_lrn_l3 hi_kcfe_lrn_mc hi_kcfe_mc_list hi_kcfe_lrn_vxlan hi_khslink \
hi_knet_cdev hi_tvsensor"

wait_base() {
	i=0
	while [ $i -lt 60 ]; do
		ok=1
		for m in hi_kcfe_lrn hi_kcfe_pub ksecurec hi_kpie hi_basic; do
			[ -d "/sys/module/$m" ] || ok=0
		done
		[ $ok = 1 ] && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

stage_ko() {
	for src in /plugins/openwrt/vendor/hwaccel-ko \
	           /plugins/openwrt/vendor/lib/hisilicon/ko \
	           /plugins/openwrt/vendor/lib/modules/5.10.0; do
		[ -d "$src" ] || continue
		for m in $MODULES; do
			dst="$KO/$m.ko"
			[ -e "$dst" ] && continue
			[ -f "$src/$m.ko" ] || continue
			mkdir -p "$KO" 2>/dev/null || return 0
			if cp -f "$src/$m.ko" "$dst.tmp" 2>/dev/null && mv -f "$dst.tmp" "$dst" 2>/dev/null; then
				log "stage $m.ko from $src"
			else
				rm -f "$dst.tmp" 2>/dev/null
			fi
		done
	done
}

load_one() {
	name=$1
	mod=$(echo "$name" | tr '-' '_')
	if grep -q "^${mod} " /proc/modules 2>/dev/null; then
		return 0
	fi
	f="$KO/${name}.ko"
	if [ ! -f "$f" ]; then
		log "skip $name: 缺少 $f"
		return 0
	fi
	if insmod "$f" 2>"$ERR"; then
		log "insmod $name"
	else
		log "insmod $name 失败: $(cat "$ERR" 2>/dev/null)"
	fi
}

write_proc() {
	path=$1; val=$2; label=$3
	[ -e "$path" ] || return 0
	if echo "$val" > "$path" 2>/dev/null; then
		log "set $label=$val"
	else
		log "set $label 失败"
	fi
}

set_cpufreq() {
	d=/sys/devices/system/cpu/cpu0/cpufreq
	[ -d "$d" ] || { log "cpufreq 未就绪"; return 0; }

	# 默认沿用原厂 1.2 GHz；可在 LuCI 控制中心调整，结果保存在 cpu_freq
	freq=1200000
	if [ -f "$ROOT/cpu_freq" ]; then
		v=$(tr -d ' \r\n' < "$ROOT/cpu_freq" 2>/dev/null)
		case "$v" in
			''|*[!0-9]*) ;;
			*) freq=$v ;;
		esac
	fi
	avail=$(cat "$d/scaling_available_frequencies" 2>/dev/null | tr -s ' ')
	if [ -n "$avail" ]; then
		case " $avail " in
			*" $freq "*) ;;
			*) log "频点 $freq kHz 不可用，回退 1200000"; freq=1200000 ;;
		esac
	fi
	echo userspace > "$d/scaling_governor" 2>/dev/null
	echo "$freq" > "$d/scaling_setspeed" 2>/dev/null
	log "cpufreq $(cat "$d/scaling_governor" 2>/dev/null) $(cat "$d/scaling_cur_freq" 2>/dev/null) kHz"
}

apply_tuning() {
	ct=/proc/sys/net/netfilter/nf_conntrack_max
	[ -e "$ct" ] || ct=/proc/sys/net/nf_conntrack_max
	write_proc "$ct" 61000 nf_conntrack_max
	write_proc /proc/sys/net/netfilter/nf_conntrack_checksum 0 nf_conntrack_checksum
	write_proc /proc/sys/net/netfilter/nf_conntrack_udp_timeout 180 nf_conntrack_udp_timeout
	write_proc /proc/sys/net/netfilter/nf_conntrack_tcp_timeout_established 86400 nf_conntrack_tcp_timeout_established
	write_proc /proc/sys/net/core/rmem_max 1048576 rmem_max
	write_proc /proc/sys/net/core/wmem_max 1048576 wmem_max

	# 原厂 hsan_boot：port=4 的 pri 0..3 调度权重设为 10（其余端口保持原值）
	if [ -w /proc/hsan/lsw/queue/schedule ]; then
		ok=1
		for pri in 0 1 2 3; do
			echo "4 $pri 10" > /proc/hsan/lsw/queue/schedule 2>/dev/null || ok=0
		done
		[ $ok = 1 ] && log "set lsw queue/schedule port=4 pri=0..3 weight=10"
	fi
}

# 互斥：uci-defaults 与 cron @reboot 可能同时触发
if ! mkdir "$LOCK" 2>/dev/null; then
	exit 0
fi

stage_ko

if ! wait_base; then
	log "基础转发模块未就绪（hi_kcfe_lrn/hi_kcfe_pub/ksecurec/hi_kpie/hi_basic），跳过原厂扩展"
	rmdir "$LOCK" 2>/dev/null
	exit 0
fi

for m in $MODULES; do
	load_one "$m"
done

set_cpufreq
apply_tuning

rm -f "$ERR" 2>/dev/null
rmdir "$LOCK" 2>/dev/null
exit 0
