#!/bin/bash
# 从上游源码复现本项目使用的两个二进制。
#
# 目标设备：RAX3000H（Cortex-A9，soft-float，无 VFP/NEON，musl）
# 产物：out/wg、out/boringtun-cli，均为静态链接
#
# 依赖：git curl xz tar make gcc python3，以及 rustup（脚本会自动装目标三元组）
# 交叉工具链从 musl.cc 取；单连接常被限速，脚本用分块并行下载。
#
#   ./build.sh              # 全流程
#   SKIP_TOOLCHAIN=1 ./build.sh   # 已有 ./tc 时跳过下载
set -e
cd "$(dirname "$0")"
B=$PWD
SRC=$B/../src
PATCHES=$B/../patches

WGTOOLS_VER=1.0.20260223
BORINGTUN_VER=0.7.1
TC_URL=https://musl.cc/arm-linux-musleabi-cross.tgz
TC_SIZE=102611361
RUST_TARGET=armv7-unknown-linux-musleabi
CROSS=arm-linux-musleabi

mkdir -p "$SRC" out

# ---------------------------------------------------------------- 工具链
if [ ! -x "$B/tc/bin/${CROSS}-gcc" ] && [ "${SKIP_TOOLCHAIN:-0}" != 1 ]; then
	echo "===== 下载交叉工具链 ====="
	if [ ! -s arm-cross.tgz ] || [ "$(stat -c%s arm-cross.tgz)" != "$TC_SIZE" ]; then
		N=16
		CHUNK=$(( (TC_SIZE + N - 1) / N ))
		mkdir -p parts
		for i in $(seq 0 $((N-1))); do
			s=$(( i * CHUNK )); e=$(( s + CHUNK - 1 ))
			[ "$e" -ge "$TC_SIZE" ] && e=$(( TC_SIZE - 1 ))
			want=$(( e - s + 1 ))
			f="parts/p$(printf %02d "$i")"
			have=0; [ -f "$f" ] && have=$(stat -c%s "$f")
			[ "$have" = "$want" ] && continue
			curl -sL --retry 8 --retry-delay 3 -m 1800 -r "${s}-${e}" -o "$f" "$TC_URL" &
		done
		wait
		cat parts/p* > arm-cross.tgz
	fi
	[ "$(stat -c%s arm-cross.tgz)" = "$TC_SIZE" ] || { echo "工具链下载不完整，重跑本脚本续传"; exit 1; }
	mkdir -p tc && tar xf arm-cross.tgz -C tc --strip-components=1
fi

export PATH="$B/tc/bin:$HOME/.cargo/bin:$PATH"
export CC=${CROSS}-gcc AR=${CROSS}-ar RANLIB=${CROSS}-ranlib STRIP=${CROSS}-strip
${CROSS}-gcc --version | head -1

# ---------------------------------------------------------------- 源码
# ../src 已随仓库提供「打好补丁」的源码（上游 commit 见 src/PROVENANCE.txt）。
# 仅当缺失时才从上游 clone。
echo "===== 取上游源码 ====="
mkdir -p "$SRC"
[ -d "$SRC/wireguard-tools" ] || git clone --depth 1 https://git.zx2c4.com/wireguard-tools "$SRC/wireguard-tools"
[ -d "$SRC/boringtun" ]       || git clone --depth 1 https://github.com/cloudflare/boringtun "$SRC/boringtun"

# 用 patch 而非 git apply：随仓库分发的源码树已剔除 .git。
# 先反向 dry-run 判断是否已应用，避免重复打补丁。
apply_patch() {
	if patch -p1 -R --dry-run -s -d "$1" < "$2" >/dev/null 2>&1; then
		echo "  已应用（跳过）：$(basename "$2")"
	else
		patch -p1 -s -d "$1" < "$2" && echo "  已应用：$(basename "$2")"
	fi
}
echo "===== 打补丁 ====="
apply_patch "$SRC/wireguard-tools" "$PATCHES/0001-wireguard-tools-userspace-quirks.patch"
apply_patch "$SRC/boringtun"       "$PATCHES/0002-boringtun-absolute-handshake-time.patch"

# ---------------------------------------------------------------- wg
echo "===== 编译 wireguard-tools ====="
make -C "$SRC/wireguard-tools/src" clean >/dev/null 2>&1 || true
make -C "$SRC/wireguard-tools/src" PLATFORM=linux CC=${CROSS}-gcc LDFLAGS="-static" -j"$(nproc)"
${STRIP} "$SRC/wireguard-tools/src/wg"
cp "$SRC/wireguard-tools/src/wg" out/wg

# ---------------------------------------------------------------- boringtun
echo "===== 编译 boringtun-cli ====="
rustup target add "$RUST_TARGET"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABI_LINKER=${CROSS}-gcc
export CC_armv7_unknown_linux_musleabi=${CROSS}-gcc
export AR_armv7_unknown_linux_musleabi=${CROSS}-ar
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABI_RUSTFLAGS="-C target-feature=+crt-static"
(cd "$SRC/boringtun" && cargo build --release --target "$RUST_TARGET" -p boringtun-cli)
${STRIP} "$SRC/boringtun/target/$RUST_TARGET/release/boringtun-cli"
cp "$SRC/boringtun/target/$RUST_TARGET/release/boringtun-cli" out/boringtun-cli

echo "===== 产物 ====="
ls -l out/
sha256sum out/wg out/boringtun-cli
echo
echo "安全自检：确认 VFP/NEON 只出现在运行时能力检测后才走的分支里"
echo "  ./check-vfp.sh"