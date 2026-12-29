#!/bin/bash
# 本地/CI 通用：macOS + Xcode（iphoneos SDK），免 brew：codesign 签名 + tar/ar 手工组 deb
set -eu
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

strip -x "$OUT_DYLIB"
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
rm -f "$OUT"
# 免 dpkg-deb：tar + 手写 ar 组装（与 pack-deb.sh 同模板）
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
if tar --version 2>/dev/null | grep -q 'GNU tar'; then TAR_OWN="--owner=0 --group=0"; else TAR_OWN="--uid 0 --gid 0"; fi
printf '2.0\n' > "$WORK/debian-binary"
(cd "$ROOT/DEBIAN" && COPYFILE_DISABLE=1 tar $TAR_OWN --format=ustar -cJf "$WORK/control.tar.xz" ./control)
(cd "$ROOT" && COPYFILE_DISABLE=1 tar $TAR_OWN --format=ustar -cJf "$WORK/data.tar.xz" ./Library)
python3 - "$OUT" "$WORK/debian-binary" "$WORK/control.tar.xz" "$WORK/data.tar.xz" <<'PY_AR'
import sys, os
out, members = sys.argv[1], sys.argv[2:]
with open(out, 'wb') as fp:
    fp.write(b'!<arch>\n')
    for path in members:
        data = open(path, 'rb').read()
        header = ('%-16s%-12d%-6d%-6d%-8s%-10d`\n' % (os.path.basename(path), 0, 0, 0, '100644', len(data))).encode()
        assert len(header) == 60
        fp.write(header); fp.write(data)
        if len(data) % 2: fp.write(b'\n')
PY_AR
echo "built: $OUT"
ls -la "$OUT"
