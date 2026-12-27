#!/bin/bash
# Build and test local archives. No network publishing or Developer ID signing.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
name="File-Toolkit-$version"
platform="$name-$(uname -m)"
out="$PWD/Releases"
mkdir -p .build "$out"
work=$(mktemp -d "$PWD/.build/release.XXXXXX")
trap 'rm -rf "$work"' EXIT
files=()
selected=(.gitignore README.md Docs Resources Native Scripts Sources Tests build.sh test.sh)
case "$#" in
    0) ./build.sh; ./build.sh --portable ;;
    1) test "$1" = --use-build || { echo "Usage: $0 [--use-build]" >&2; exit 2; }
       for app in ".build/File Toolkit.app" ".build/portable/File Toolkit.app"; do
           bin="$app/Contents/MacOS/FileToolkit"
           test -x "$bin"
           if [ -n "$(find Sources Native Resources build.sh Scripts/prepare-*.sh -type f -newer "$bin" -print -quit)" ]; then
               echo "请先重新构建 $app" >&2; exit 1
           fi
       done ;;
    *) echo "Usage: $0 [--use-build]" >&2; exit 2 ;;
esac

verify_archive() {
    local app=$1 variant=$2 archive=$3
    echo "打包 $archive"
    ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$work/$archive"
    unzip -tqq "$work/$archive"
    mkdir "$work/$variant"
    ditto -x -k "$work/$archive" "$work/$variant"
    local extracted="$work/$variant/File Toolkit.app"
    test "$(plutil -extract CFBundleShortVersionString raw "$extracted/Contents/Info.plist")" = "$version"
    Scripts/verify-app.sh "$extracted" "$variant"
    files+=("$archive")
}
verify_archive ".build/File Toolkit.app" lite "$platform-lite.zip"
verify_archive ".build/portable/File Toolkit.app" full "$platform.zip"
if [ -e .git ]; then
    if [ -n "$(git status --porcelain --untracked-files=all -- "${selected[@]}")" ]; then
        echo "有未提交的改动，无法从当前提交生成对应源码包。" >&2
        exit 1
    fi
    git archive --format=zip --prefix=FileToolkit/ -o "$work/$name-source.zip" HEAD -- "${selected[@]}"
    unzip -tqq "$work/$name-source.zip"
    files+=("$name-source.zip")
fi
(
    cd "$work"
    shasum -a 256 "${files[@]}" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
files+=("SHA256SUMS")
for file in "${files[@]}"; do
    mv -f "$work/$file" "$out/$file"
done
(cd "$out"; shasum -a 256 -c SHA256SUMS)
printf '本地发布文件位于 %s\n' "$out"
