#!/bin/bash
# Create signed release assets locally. Nothing is published by this script.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if [[ $# != 2 || ! "$1" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ || "$1" == */. || "$1" == */.. || ! "$2" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "用法  ./scripts/release.sh OWNER/REPO 0.1.1" >&2
    exit 1
fi
repo="$1"
version="$2"
tag="v$version"
out="$PWD/dist/releases/$tag"
if [[ -e "$out" ]]; then
    echo "$out 已存在，请检查版本号。" >&2
    exit 1
fi
xcrun swift build -c release
artifacts=(.build/artifacts/*/Sparkle)
bin="${artifacts[0]}/bin"
account=local.martinchen.GrokBotSidebar
stage="$(mktemp -d "$PWD/.build/release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
if [[ ! -f Updates.plist ]]; then
    "$bin/generate_keys" --account "$account"
    public="$("$bin/generate_keys" --account "$account" -p)"
    plutil -create xml1 "$stage/Updates.plist"
    plutil -insert Repository -string "$repo" "$stage/Updates.plist"
    plutil -insert PublicKey -string "$public" "$stage/Updates.plist"
    mv "$stage/Updates.plist" Updates.plist
fi
if [[ "$(plutil -extract Repository raw Updates.plist)" != "$repo" ]]; then
    echo "仓库与 Updates.plist 不一致，已停止打包。" >&2
    exit 1
fi
public="$("$bin/generate_keys" --account "$account" -p)"
if [[ "$(plutil -extract PublicKey raw Updates.plist)" != "$public" ]]; then
    echo "更新签名公钥不一致，请恢复原签名密钥。" >&2
    exit 1
fi
OUTPUT_DIR="$stage" ./scripts/build.sh "$version"
mkdir -p "$stage/assets" dist/releases
mv "$stage/GrokBotSidebar-macOS.zip" "$stage/assets/"
"$bin/generate_appcast" --account "$account" \
    --download-url-prefix "https://github.com/$repo/releases/download/$tag/" "$stage/assets"
xcrun swift scripts/verify-release.swift "$stage/assets" "$public"
mv "$stage/assets" "$out"
echo "请将 $out 中的 appcast.xml 和 GrokBotSidebar-macOS.zip 一起上传到 $tag 的正式 Release。"
