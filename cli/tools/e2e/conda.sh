#!/bin/sh
# conda 的装-跑-断言（容器内跑，debian:12 + pixi）。
#
# conda 频道的规矩：索引与包**必须相邻**（pixi 读 repodata.json.zst，
# 包在别的 URL 它不去取）⇒ 这里本地起一个 http 频道。
# conda 客户端不验 metadata 签名（TTDY 信任模型）⇒ 这个生态没有"验签"这回事。
set -e
export DEBIAN_FRONTEND=noninteractive

apt-get -qq update -o Acquire::Retries=5 -o Acquire::http::Timeout=30
apt-get install -y -qq -o Acquire::Retries=5 curl ca-certificates python3 python3-pip >/dev/null
pip3 install -q --break-system-packages zstandard >/dev/null 2>&1 || true

# 客户端：pixi（conda / mamba / micromamba 与它同一套频道协议）
cd /tmp
curl -fsSL -o pixi.tar.gz \
    https://github.com/prefix-dev/pixi/releases/latest/download/pixi-x86_64-unknown-linux-musl.tar.gz
tar xzf pixi.tar.gz
install -m 0755 pixi /usr/local/bin/pixi

work=/work
rm -rf "$work"; mkdir -p "$work/channel/linux-64"
cd "$work"

# 1. 包进频道（频道里的文件名是 <名>-<版本>-<build>.conda，不带 subdir 前缀）
for f in "$ART_DIR"/*.conda; do
    base=$(basename "$f")
    sub=${base%%-*}
    name=${base#*-}
    mkdir -p "channel/$sub"
    cp "$f" "channel/$sub/$name"
done

# 2. 生成索引（repodata.json + .zst）
python3 "$RUNNER/gen_repodata.py" --channel channel

# 3. 起本地 http
(cd channel && python3 -m http.server 8000 >/tmp/http.log 2>&1 &)
sleep 2

# 4. 客户端
pixi global install -c http://127.0.0.1:8000/ "$PKG"
export PATH="$HOME/.pixi/bin:$PATH"

# 5. 断言
. "$RUNNER/assert.sh"
run_asserts "$SPEC"
