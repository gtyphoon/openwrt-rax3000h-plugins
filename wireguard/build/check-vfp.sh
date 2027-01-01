#!/bin/bash
# 安全自检：目标 CPU（Cortex-A9）没有 VFP/NEON，任何被实际执行的 VFP 指令都会 SIGILL。
#
# 判据不是「二进制里有没有 VFP」，而是「VFP 是否只出现在运行时能力检测之后才走的分支」。
# ring 会为 ARM 编译 NEON 版 ChaCha20，但调用点由 HWCAP 检测门控。
#
# 用法：./check-vfp.sh [out目录]
set -e
cd "$(dirname "$0")"
OUT=${1:-out}
TC=$PWD/tc/bin
OD=$TC/arm-linux-musleabi-objdump
RE=$TC/arm-linux-musleabi-readelf
NM=$TC/arm-linux-musleabi-nm

[ -x "$OD" ] || { echo "需要交叉工具链（先跑 build.sh）"; exit 1; }

VFP_RE='\t(vldr|vstr|vmov|vadd|vsub|vmul|vdiv|vcvt|vcmp|vpush|vpop|vfma|vmsr|vmrs|vld1|vst1|veor|vshl|vshr|vqadd|vrev|vtbl|vdup)[. \t]'

for f in "$OUT/wg" "$OUT/boringtun-cli"; do
	echo "===== $f ====="
	"$RE" -A "$f" | grep -iE 'Tag_CPU_arch|FP_arch|SIMD' || true
	"$OD" -d "$f" > /tmp/chk.asm
	n=$(grep -cE "$VFP_RE" /tmp/chk.asm || true)
	echo "VFP/NEON 指令数：$n"
	[ "$n" = 0 ] && { echo "  无浮点指令，安全"; continue; }

	# strip 后没符号，需要带符号版本才能定位归属
	SYM=$f
	BT=$PWD/../src/boringtun/target/armv7-unknown-linux-musleabi/release/boringtun-cli
	if [ -f "$BT" ] && "$NM" "$BT" >/dev/null 2>&1; then
		SYM=$BT
	fi
	if "$NM" "$SYM" 2>/dev/null | grep -q .; then
		"$OD" -d "$SYM" > /tmp/chk-sym.asm
		echo "按函数归属："
		awk -v re="$VFP_RE" '/^[0-9a-f]+ <.*>:/{fn=$2} $0 ~ re {print "  " fn}' /tmp/chk-sym.asm \
			| sort | uniq -c | sort -rn
		echo "预期：全部落在 *_neon 之类的运行时可选实现里。"
		echo "若出现在普通函数中，不要部署到无 VFP 的设备。"
	else
		echo "  （二进制已 strip，无法按符号定位；用未 strip 的构建产物复核）"
	fi
done