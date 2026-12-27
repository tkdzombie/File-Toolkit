#!/bin/bash
# Fail closed on unexpected content. Publish complete verified files only.
set -euo pipefail
target=$1
digest=$2
url=$3
timeout=$4
valid() {
    local hash
    test -f "$1" && test ! -L "$1" || return 1
    hash=$(shasum -a 256 < "$1") || return 1
    test "${hash%% *}" = "$digest"
}
writable_path() {
    test ! -L "$target" && { test ! -e "$target" || test -f "$target"; }
}
writable_path || { echo "依赖路径不是普通文件 $target" >&2; exit 1; }
if valid "$target"; then exit 0; fi
if [ "${TOOLKIT_OFFLINE:-0}" = 1 ]; then
    echo "离线依赖缺失或校验失败 $target" >&2
    exit 1
fi
part=$(mktemp "$target.download.XXXXXX")
trap 'rm -f "$part"' EXIT
for attempt in 1 2 3; do
    printf '下载 %s (%d/3)\n' "$(basename "$target")" "$attempt" >&2
    if curl -q --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 15 \
        --max-time "$timeout" --speed-limit 256 --speed-time 30 -o "$part" "$url"; then
        if ! valid "$part"; then
            echo "SHA-256 校验失败 $target" >&2
            exit 1
        fi
        writable_path || exit 1
        mv -f "$part" "$target"
        valid "$target" || exit 1
        exit 0
    fi
    : > "$part"
done
printf '无法下载 %s，请检查网络或使用离线构建包。\n' "$target" >&2
exit 1
