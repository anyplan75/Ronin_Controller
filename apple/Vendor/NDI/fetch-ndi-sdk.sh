#!/usr/bin/env bash
# NDI SDK for Apple을 받아 Vendor에만 풉니다. /Library 설치·sudo 불필요.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
TMP="${TMPDIR:-/tmp}/ronin-ndi-sdk-$$"
PKG_URL="https://downloads.ndi.tv/SDK/NDI_SDK_Mac/Install_NDI_SDK_v6_Apple.pkg"

cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

mkdir -p "$TMP/extract" "$TMP/payload"
echo "다운로드: $PKG_URL"
curl -fL --retry 3 --retry-delay 2 -o "$TMP/ndi.pkg" "$PKG_URL"
cd "$TMP/extract"
xar -xf "$TMP/ndi.pkg"
cd "$TMP/payload"
gunzip -c "$TMP/extract/NDI_SDK_Component.pkg/Payload" | cpio -idmu
SRC="$TMP/payload/NDI SDK for Apple"
test -f "$SRC/lib/iOS/libndi_ios.a"
test -f "$SRC/include/Processing.NDI.Lib.h"

rm -rf "$ROOT/include" "$ROOT/lib" "$ROOT/licenses"
mkdir -p "$ROOT/include" "$ROOT/lib/iOS" "$ROOT/lib/macOS" "$ROOT/licenses"
cp -R "$SRC/include/." "$ROOT/include/"
cp "$SRC/lib/iOS/libndi_ios.a" "$ROOT/lib/iOS/"
cp "$SRC/lib/macOS/libndi.dylib" "$ROOT/lib/macOS/"
cp "$SRC/licenses/libndi_licenses.txt" "$ROOT/licenses/" 2>/dev/null \
  || cp "$SRC/lib/macOS/libndi_licenses.txt" "$ROOT/licenses/"
echo "NDI SDK for Apple (Install_NDI_SDK_v6_Apple.pkg)" > "$ROOT/VERSION.txt"
echo "완료: $ROOT (lib/iOS $(du -h "$ROOT/lib/iOS/libndi_ios.a" | awk '{print $1}'))"
