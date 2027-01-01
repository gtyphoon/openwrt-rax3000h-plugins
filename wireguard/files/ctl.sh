#!/bin/sh
# /plugins/wg/ctl.sh — 用户态 WireGuard 设备控制层
#
# boringtun-cli : 创建 TUN 设备 + 监听 UAPI socket(/var/run/wireguard/<if>.sock) + 跑 WG 协议
# wg            : 通过同一个 socket 下发/读取配置
#                 （wireguard-tools 检测到 socket 存在时自动走 userspace 协议）
#
# 不依赖内核 wireguard link type，不依赖 overlayfs。
#
# 注意本机环境限制（已实测）：
#   - BusyBox sleep 不支持小数，只能用整数秒
#   - 没有 usleep
#   - 有 setsid，用它让 boringtun 脱离 netifd 的进程组，避免被 netifd 收尾时杀掉

BIN=/plugins/wg/bin
RUN=/var/run/wireguard

log() { echo "wgctl: $*" >&2; logger -t wgctl -- "$*" 2>/dev/null; }

uci_get() { uci -q get "network.$1" 2>/dev/null; }

ready() {
	[ -e "/sys/class/net/$1" ] && [ -S "$RUN/$1.sock" ]
}

# ---------------------------------------------------------------- ensure
# 确保 boringtun 在跑、TUN 与 UAPI socket 就绪。幂等。
do_ensure() {
	ifn="$1"

	[ -n "$ifn" ] || { log "ensure: 需要接口名"; return 1; }

	case "$ifn" in
		*[!A-Za-z0-9_.-]*) log "接口名非法: $ifn"; return 1 ;;
	esac

	[ -x "$BIN/boringtun-cli" ] || { log "缺少 $BIN/boringtun-cli"; return 1; }

	mkdir -p "$RUN"

	ready "$ifn" && return 0

	if [ ! -e "/sys/class/net/$ifn" ]; then
		# setsid + 重定向：完全脱离调用者的会话与进程组
		setsid "$BIN/boringtun-cli" "$ifn" \
			--foreground \
			--disable-drop-privileges \
			--disable-multi-queue \
			-t 1 \
			-v info \
			-l "/tmp/boringtun-$ifn.log" \
			</dev/null >>"/tmp/boringtun-$ifn.out" 2>&1 &
	fi

	# 创建通常 <100ms，先无延迟探一轮，再按秒兜底
	i=0
	while [ "$i" -lt 10 ]; do
		ready "$ifn" && return 0
		sleep 1
		i=$((i + 1))
	done

	log "TUN/socket 就绪超时: $ifn（见 /tmp/boringtun-$ifn.log）"
	return 1
}

# ---------------------------------------------------------------- stop
do_stop() {
	ifn="$1"
	[ -n "$ifn" ] || return 1

	for p in $(pidof boringtun-cli 2>/dev/null); do
		cmd=$(tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null)
		case "$cmd" in
			*"boringtun-cli $ifn "*|*"boringtun-cli $ifn")
				kill "$p" 2>/dev/null
				;;
		esac
	done

	i=0
	while [ -e "/sys/class/net/$ifn" ] && [ "$i" -lt 5 ]; do
		sleep 1
		i=$((i + 1))
	done

	rm -f "$RUN/$ifn.sock" 2>/dev/null
	return 0
}

# ---------------------------------------------------------------- status
do_status() {
	ifn="$1"
	if ready "$ifn"; then
		"$BIN/wg" show "$ifn" 2>&1
		ip -o addr show "$ifn" 2>/dev/null
	else
		echo "(接口 $ifn 未运行)"
		return 1
	fi
}

case "$1" in
	ensure) shift; do_ensure "$@" ;;
	stop)   shift; do_stop   "$@" ;;
	status) shift; do_status "$@" ;;
	*)
		echo "用法: ctl.sh {ensure|stop|status} <接口名>"
		exit 1
		;;
esac
