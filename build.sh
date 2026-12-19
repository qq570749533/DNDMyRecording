#!/bin/bash
# 本地/CI 通用：macOS + Xcode（iphoneos SDK）+ ldid + dpkg-deb
set -e
cd "$(dirname "$0")"

VERSION=$(grep '^Version:' control | awk '{print $2}')
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
mkdir -p build

xcrun --sdk iphoneos clang \
	-arch arm64e \
	-miphoneos-version-min=13.0 \
	-isysroot "$SDK" \
	-dynamiclib \
	-fobjc-arc \
	-fobjc-exceptions \
	-O2 -fvisibility=hidden -Wall \
	-Wl,-no_fixup_chains \
	-Wl,-dead_strip \
	-framework Foundation \
	-o build/DNDMyRecordingFix.dylib \
	DNDMyRecordingFix.m

ldid -S build/DNDMyRecordingFix.dylib
strip -x build/DNDMyRecordingFix.dylib || true
ldid -S build/DNDMyRecordingFix.dylib

ROOT=build/root
rm -rf "$ROOT"
mkdir -p "$ROOT/DEBIAN" "$ROOT/Library/MobileSubstrate/DynamicLibraries"
cp control "$ROOT/DEBIAN/control"
cp build/DNDMyRecordingFix.dylib "$ROOT/Library/MobileSubstrate/DynamicLibraries/"
cp DNDMyRecordingFix.plist "$ROOT/Library/MobileSubstrate/DynamicLibraries/"
# 只有带 chained fixups 的二进制才需要 roothide 的 AutoPatches 重定位软链
if otool -l build/DNDMyRecordingFix.dylib | grep -q LC_DYLD_CHAINED_FIXUPS; then
	echo "chained fixups: yes -> 附带 .roothidepatch 软链"
	ln -sfn /usr/lib/DynamicPatches/AutoPatches.dylib \
		"$ROOT/Library/MobileSubstrate/DynamicLibraries/DNDMyRecordingFix.dylib.roothidepatch"
else
	echo "chained fixups: no -> 经典 bind 表，无需软链"
fi
chmod 755 "$ROOT/Library/MobileSubstrate/DynamicLibraries/DNDMyRecordingFix.dylib"
chmod 644 "$ROOT/Library/MobileSubstrate/DynamicLibraries/DNDMyRecordingFix.plist" "$ROOT/DEBIAN/control"

OUT="com.wkk.dndmyrecording_${VERSION}_iphoneos-arm64e.deb"
rm -f *.deb
dpkg-deb -b --root-owner-group "$ROOT" "$OUT"
echo "built: $OUT"
dpkg-deb -c "$OUT"
