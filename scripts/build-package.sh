#!/bin/sh
# 用 OpenWrt SDK 构建 tust-auth 安装包。
#
# OpenWrt 25.12 及更新版本的 SDK 会生成 .apk，使用 opkg 的 SDK
# （例如 OpenWrt 24.10）会生成 .ipk。产物复制到仓库的 out/ 目录。

set -eu

usage() {
	cat <<'EOF'
用法: scripts/build-package.sh <OpenWrt SDK 根目录>

示例:
  sh scripts/build-package.sh ~/openwrt-sdk-25.12.0
EOF
}

if [ "$#" -ne 1 ]; then
	usage >&2
	exit 2
fi

SDK_DIR=$1
if [ ! -f "$SDK_DIR/rules.mk" ] || [ ! -d "$SDK_DIR/package" ]; then
	echo "错误: $SDK_DIR 不是 OpenWrt SDK 根目录" >&2
	exit 2
fi

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT_DIR=$REPO_DIR/out

rm -rf "$SDK_DIR/package/tust-auth"
cp -R "$REPO_DIR/package/tust-auth" "$SDK_DIR/package/"

make -C "$SDK_DIR" defconfig
make -C "$SDK_DIR" package/tust-auth/clean
make -C "$SDK_DIR" package/tust-auth/compile V=s

mkdir -p "$OUT_DIR"
artifact_list=$(mktemp)
trap 'rm -f "$artifact_list"' EXIT

find "$SDK_DIR/bin" -type f \
	\( -name 'tust-auth_*.ipk' -o -name 'tust-auth-*.apk' \) > "$artifact_list"

if [ ! -s "$artifact_list" ]; then
	echo "错误: SDK 中没有找到 tust-auth 安装包" >&2
	exit 1
fi

while IFS= read -r artifact; do
	cp -f "$artifact" "$OUT_DIR/"
	echo "生成: $OUT_DIR/$(basename "$artifact")"
done < "$artifact_list"
