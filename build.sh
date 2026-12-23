#!/bin/sh
# 编 spinip 的全套产物：
#   1.0.0-dev/out/lib/libx_spinip.<ext>   导出层（能力本体：站点库 + CIDR / IP 归类）
#   1.0.0-dev/out/lua/spinip.so           Lua 入口
#
# 用法：sh build.sh [zig 目标]
set -eu

HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
VDIR="$HERE/1.0.0-dev"
OUT="$VDIR/out"
TARGET="${1:-aarch64-macos}"

case "$TARGET" in
    *darwin*|*macos*) EXT="dylib" ;;
    *windows*)       EXT="dll" ;;
    *)               EXT="so" ;;
esac
LUA_INC="${LUA_INC:-/opt/homebrew/opt/lua/include/lua}"

mkdir -p "$OUT/lib" "$OUT/lua"

echo "== 导出层（Zig）=="
# **-O ReleaseFast**：zig build-lib 的默认是 **Debug** ⇒ 会带调试信息（2.19 MB ⇒ 0.23 MB）
( cd "$VDIR/core" && zig build-lib -dynamic -lc --name spinip -O ReleaseFast xpkg.zig )
cp "$VDIR/core/libspinip.$EXT" "$OUT/lib/libx_spinip.$EXT" 2>/dev/null \
  || cp "$VDIR/core/libspinip.dylib" "$OUT/lib/libx_spinip.$EXT"

UNDEF=""
case "$TARGET" in *darwin*|*macos*) UNDEF="-undefined dynamic_lookup" ;; esac

echo "== lua =="
zig cc -shared -fPIC -O2 -target "$TARGET" $UNDEF -I "$LUA_INC" \
    -o "$OUT/lua/spinip.so" "$VDIR/targets/lua_spinip.c"

find "$OUT" -type f | sort
