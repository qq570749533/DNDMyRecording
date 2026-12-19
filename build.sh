#!/bin/bash
# 本地/CI 通用：macOS + Xcode（iphoneos SDK）+ ldid + dpkg-deb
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
		-miphoneos-version-min=13.0 \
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

ldid -S "$OUT_DYLIB"
strip -x "$OUT_DYLIB" || true
ldid -S "$OUT_DYLIB"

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
dpkg-deb -b --root-owner-group "$ROOT" "$OUT"
echo "built: $OUT"
dpkg-deb -c "$OUT"
