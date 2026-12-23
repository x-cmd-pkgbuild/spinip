#!/bin/sh
set -eu
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
cd "$ROOT"
LUA_CPATH="$ROOT/out/lua/?.so;;" lua test/lua_spinip.lua
