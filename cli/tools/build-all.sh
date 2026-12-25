#!/bin/sh
# Build spinip CLI packages in four formats: deb / rpm / apk / conda.
#
# Why all four here: the ecosystem repos (x-cmd/deb, x-cmd/rpm, x-cmd/apk,
# x-cmd/conda-pkg) only take the artifacts, build the index, sign the metadata
# and publish. Packing happens exactly once, here, so all four formats always
# come from the same source and the same version.
#
# Output goes to cli/out/ ; CI uploads it to the release (tag spinip-<version>).
#
# Usage:
#   cli/tools/build-all.sh [version]
# Env:
#   SPINIP_UPSTREAM_REPO   default spinip/spinip
#   OUT_DIR                default cli/out
set -eu

HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
CLI="$(CDPATH= cd -- "$HERE/.." && pwd)"

if [ $# -ge 1 ]; then
    VERSION="$1"
else
    VERSION="$(python3 - "$CLI/manifest.yml" <<'PYEOF'
import sys, yaml
m = yaml.safe_load(open(sys.argv[1]))
print(m["releases"][0]["version"])
PYEOF
)"
fi
OUT_DIR="${OUT_DIR:-$CLI/out}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

UPSTREAM_REPO="${SPINIP_UPSTREAM_REPO:-spinip/spinip}"
BASE="https://github.com/${UPSTREAM_REPO}/releases/download/v${VERSION}"

mkdir -p "$OUT_DIR" "$WORK/assets"
echo "== spinip $VERSION (upstream: $UPSTREAM_REPO)"

# Asset names + sha256 come from the manifest (single source of truth)
eval "$(python3 - "$CLI/manifest.yml" "$VERSION" <<'PYEOF'
import sys, yaml
m = yaml.safe_load(open(sys.argv[1]))
ver = sys.argv[2]
rel = next((r for r in m["releases"] if str(r["version"]) == ver), None)
if rel is None:
    sys.exit("no such version in manifest: " + ver)
for tree, a in rel["assets"].items():
    key = tree.replace(".", "_").upper()
    print("ASSET_%s='%s'" % (key, a["file"]))
    print("SHA_%s='%s'" % (key, a["sha256"]))
PYEOF
)"

# Local cache dir (optional): assets already downloaded are reused
ASSET_DIR="${SPINIP_ASSET_DIR:-}"

fetch() {
    name="$1"; sha="$2"; dest="$WORK/assets/$name"
    [ -f "$dest" ] && return 0
    if [ -n "$ASSET_DIR" ] && [ -f "$ASSET_DIR/$name" ]; then
        cp "$ASSET_DIR/$name" "$dest"
        got="$(sha256sum "$dest" | cut -d' ' -f1)"
        [ "$got" = "$sha" ] || { echo "sha256 mismatch (cached): $name" >&2; exit 1; }
        return 0
    fi
    echo "-- fetch $name"
    for i in 1 2 3; do
        if curl -fsSL --http1.1 --retry 3 -o "$dest" "$BASE/$name"; then
            got="$(sha256sum "$dest" | cut -d' ' -f1)"
            if [ "$got" != "$sha" ]; then
                echo "sha256 mismatch: $name" >&2
                exit 1
            fi
            return 0
        fi
    done
    echo "download failed: $name" >&2
    exit 1
}

fetch "$ASSET_LINUX_ARM64_MUSL" "$SHA_LINUX_ARM64_MUSL"
fetch "$ASSET_LINUX_X64_MUSL" "$SHA_LINUX_X64_MUSL"

DESC="Speed-pin the fastest edge IPs into /etc/hosts"

# ---- deb (needs ar -> debian container) ----
docker run --rm --platform linux/amd64 \
    -v "$WORK:/w" -v "$OUT_DIR:/out" -v "$HERE:/tools:ro" \
    mirror.gcr.io/library/debian:12 sh -c '
        apt-get update -qq >/dev/null 2>&1
        apt-get install -y -qq binutils xz-utils curl >/dev/null 2>&1
        sh /tools/build-cli-deb.sh spinip '"$VERSION"' amd64 "file:///w/assets/'"$ASSET_LINUX_X64_MUSL"'" "'"$SHA_LINUX_X64_MUSL"'" /out "'"$DESC"'"
        sh /tools/build-cli-deb.sh spinip '"$VERSION"' arm64 "file:///w/assets/'"$ASSET_LINUX_ARM64_MUSL"'" "'"$SHA_LINUX_ARM64_MUSL"'" /out "'"$DESC"'"
        chmod 644 /out/* 2>/dev/null || true
    '

# ---- rpm (needs rpmbuild -> fedora container) ----
docker run --rm --platform linux/amd64 \
    -v "$WORK:/w" -v "$OUT_DIR:/out" -v "$HERE:/tools:ro" \
    quay.io/fedora/fedora:41 sh -c '
        dnf install -y -q rpm-build curl >/dev/null 2>&1
        sh /tools/build-cli-rpm.sh spinip '"$VERSION"' x86_64 "file:///w/assets/'"$ASSET_LINUX_X64_MUSL"'" "'"$SHA_LINUX_X64_MUSL"'" /out "'"$DESC"'"
        chmod 644 /out/* 2>/dev/null || true
    '

# rpm aarch64: rpmbuild refuses to cross-build -> run in an arm64 container
docker run --rm --platform linux/arm64 \
    -v "$WORK:/w" -v "$OUT_DIR:/out" -v "$HERE:/tools:ro" \
    quay.io/fedora/fedora:41 sh -c '
        dnf install -y -q rpm-build curl >/dev/null 2>&1
        sh /tools/build-cli-rpm.sh spinip '"$VERSION"' aarch64 "file:///w/assets/'"$ASSET_LINUX_ARM64_MUSL"'" "'"$SHA_LINUX_ARM64_MUSL"'" /out "'"$DESC"'"
        chmod 644 /out/* 2>/dev/null || true
    '

# ---- apk (needs abuild -> alpine container; Alpine wants musl, we ship musl) ----
docker run --rm --platform linux/amd64 \
    -v "$WORK:/w" -v "$OUT_DIR:/out" -v "$HERE:/tools:ro" \
    mirror.gcr.io/library/alpine:latest sh -c '
        apk add --no-cache abuild bash curl xz openssl build-base >/dev/null 2>&1
        export WORK=/tmp/abuild
        mkdir -p "$WORK"
        sh /tools/build-apk.sh spinip '"$VERSION"' x86_64 "file:///w/assets/'"$ASSET_LINUX_X64_MUSL"'" "'"$SHA_LINUX_X64_MUSL"'" /out
        chmod 644 /out/* 2>/dev/null || true
    '

# apk aarch64: abuild only builds the host arch -> run in an arm64 container
docker run --rm --platform linux/arm64 \
    -v "$WORK:/w" -v "$OUT_DIR:/out" -v "$HERE:/tools:ro" \
    mirror.gcr.io/library/alpine:latest sh -c '
        apk add --no-cache abuild bash curl xz openssl build-base >/dev/null 2>&1
        export WORK=/tmp/abuild
        mkdir -p "$WORK"
        sh /tools/build-apk.sh spinip '"$VERSION"' aarch64 "file:///w/assets/'"$ASSET_LINUX_ARM64_MUSL"'" "'"$SHA_LINUX_ARM64_MUSL"'" /out
        chmod 644 /out/* 2>/dev/null || true
    '

# ---- pacman (needs repo-add -> arch container) ----
docker run --rm --platform linux/amd64 \
    -v "$WORK:/w" -v "$OUT_DIR:/out" -v "$HERE:/tools:ro" \
    quay.io/archlinux/archlinux:latest sh -c '
        export WORK=/tmp/pacwork
        mkdir -p "$WORK"
        sh /tools/build-pkg.sh spinip '"$VERSION"' x86_64 "file:///w/assets/'"$ASSET_LINUX_X64_MUSL"'" "'"$SHA_LINUX_X64_MUSL"'" /out x-cmd
        chmod 644 /out/* 2>/dev/null || true
    '

# ---- conda (wraps the upstream binary; plain python is enough) ----
python3 "$HERE/build_conda.py" "$CLI/manifest.yml" --out-dir "$OUT_DIR" \
    --base-url "$BASE" --asset-dir "${SPINIP_ASSET_DIR:-}"

# conda 的包名要带 subdir 前缀（同名会互相覆盖）⇒ 统一整理到 out/ 根
for f in "$OUT_DIR"/*/*.conda; do
    [ -e "$f" ] || continue
    sub="$(basename "$(dirname "$f")")"
    mv "$f" "$OUT_DIR/$sub-$(basename "$f")"
    rmdir "$OUT_DIR/$sub" 2>/dev/null || true
done

# 产物权限：容器里造出来的文件是 600 且属主是 root
#      ⇒ runner 上的普通用户读不了（apk/conda 那几条腿就是这么挂的）
chmod 644 "$OUT_DIR"/* 2>/dev/null || true

# ---- 7. 自测（装上、跑起来、断言输出）----
# 闸门：不过就不算造好。五个生态各一个干净容器。
sh "$HERE/e2e/packages.sh" \
    --pkg spinip --version "$VERSION" \
    --out "$OUT_DIR" --spec "$CLI/test-spec.txt"

# ---- 8. 写一份「造了什么」（artifacts.json）----
# 中转层 x-cmd/pkgbuild 靠它汇总事实：格式、架构、sha256 都在里面。
# 不靠文件名反推 —— 反推猜错一次就是一次 404。
python3 "$HERE/make_artifacts.py" \
    --name spinip --version "$VERSION" \
    --repo "${SPINIP_BUILD_REPO:-x-cmd-pkgbuild/spinip}" \
    --out-dir "$OUT_DIR"

echo
echo "artifacts:"
ls -l "$OUT_DIR"
