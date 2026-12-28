#!/bin/bash
# 本地/CI 通用：macOS + Xcode（iphoneos SDK）+ 系统 codesign + scripts/pack-deb.sh（免 brew）
set -e
cd "$(dirname "$0")"

VERSION=$(grep '^Version:' control | awk '{print $2}')
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
OUT_DYLIB=build/DNDMyRecordingFix.dylib
mkdir -p build

# 优先用旧链接器 ld_classic 产出经典 bind 表（无需 .roothidepatch 软链）；
# 新版 Xcode 若移除 ld-classic，自动回退默认链接器，产物带 chained fixups 时补软链。
link() {
	xcrun --sdk iphoneos clang \
		-arch arm64e \
		-miphoneos-version-min=14.0 \
		-isysroot "$SDK" \
		-dynamiclib \
		-fobjc-arc \
		-fobjc-exceptions \
		-Os -fvisibility=hidden -Wall \
		-Wl,-no_fixup_chains \
		"$@" \
		-Wl,-dead_strip \
		-framework Foundation \
		-o "$OUT_DYLIB" \
		DNDConstants.m DNDRuntime.m DNDNotDisturb.m DNDRecordingHook.m DNDEntry.m
}

if ! link -Wl,-ld_classic; then
	echo "ld-classic 不可用，回退默认链接器"
	link
fi

# strip 会破坏签名，故先 strip 再用系统 codesign ad-hoc SHA256 签名（代替 ldid -S，无 entitlements）
strip -x "$OUT_DYLIB" || true
codesign -f -s - --digest-algorithm sha256 -i DNDMyRecordingFix.dylib "$OUT_DYLIB"

ROOT=build/root
rm -rf "$ROOT"
mkdir -p "$ROOT/DEBIAN" "$ROOT/Library/MobileSubstrate/DynamicLibraries"
cp control "$ROOT/DEBIAN/control"
cp "$OUT_DYLIB" "$ROOT/Library/MobileSubstrate/DynamicLibraries/"
cp DNDMyRecordingFix.plist "$ROOT/Library/MobileSubstrate/DynamicLibraries/"
chmod 755 "$ROOT/Library/MobileSubstrate/DynamicLibraries/DNDMyRecordingFix.dylib"
chmod 644 "$ROOT/Library/MobileSubstrate/DynamicLibraries/DNDMyRecordingFix.plist" "$ROOT/DEBIAN/control"

# 只有带 chained fixups 的二进制才需要 roothide 的 AutoPatches 重定位软链
if otool -l "$OUT_DYLIB" | grep -q LC_DYLD_CHAINED_FIXUPS; then
	echo "chained fixups: yes -> 附带 .roothidepatch 软链"
	ln -sfn /usr/lib/DynamicPatches/AutoPatches.dylib \
		"$ROOT/Library/MobileSubstrate/DynamicLibraries/DNDMyRecordingFix.dylib.roothidepatch"
else
	echo "chained fixups: no -> 经典 bind 表，无需软链"
fi

OUT="com.wkk.dndmyrecording_${VERSION}_iphoneos-arm64e.deb"
rm -f *.deb
# 免 dpkg-deb（原默认 zstd 压缩）：tar(xz -9, root:root) + 手写 ar，
# 输出到仓库根目录，文件名不变
STAGE_DIR="$ROOT" OUT_DIR=. sh scripts/pack-deb.sh
echo "built: $OUT"
