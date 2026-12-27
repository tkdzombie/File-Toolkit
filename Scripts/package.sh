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
    echo "检查离线构建包的四个依赖文件"
    TOOLKIT_OFFLINE=1 Scripts/prepare-pdf.sh --archives > "$work/archives"
    TOOLKIT_OFFLINE=1 Scripts/prepare-office.sh --archives >> "$work/archives"
    test "$(wc -l < "$work/archives")" -eq 4
    mkdir "$work/offline"
    ditto -x -k "$work/$name-source.zip" "$work/offline"
    while IFS= read -r dep; do
        case "$dep" in
            .build/deps/*|.build/office/*) ;;
            *) echo "异常路径 $dep" >&2; exit 1 ;;
        esac
        dest="$work/offline/FileToolkit/$dep"
        mkdir -p "$(dirname "$dest")"
        cp "$dep" "$dest"
    done < "$work/archives"
    (
        cd "$work/offline/FileToolkit"
        export TOOLKIT_OFFLINE=1
        Scripts/prepare-pdf.sh --archives > "$work/recheck"
        Scripts/prepare-office.sh --archives >> "$work/recheck"
        cmp "$work/archives" "$work/recheck"
        cd ..
        zip -X -q -r "$work/$platform-offline-build.zip" FileToolkit
    )
    unzip -tqq "$work/$platform-offline-build.zip"
    files+=("$platform-offline-build.zip")
fi
(
    cd "$work"
    shasum -a 256 "${files[@]}" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
# Keep prior release records only if their original checksums still verify.
if [ -f "$out/SHA256SUMS" ] && [ ! -L "$out/SHA256SUMS" ]; then
    while read -r digest old extra; do
        [[ "$digest" =~ ^[0-9a-f]{64}$ && "$old" =~ ^File-Toolkit-[a-zA-Z0-9.-]+\.zip$ && -z "$extra" ]] || continue
        [ -f "$out/$old" ] && [ ! -L "$out/$old" ] || continue
        if ! grep -Fq "  $old" "$work/SHA256SUMS"; then
            (cd "$out"; printf '%s  %s\n' "$digest" "$old" | shasum -a 256 -c -)
            printf '%s  %s\n' "$digest" "$old" >> "$work/SHA256SUMS"
        fi
    done < "$out/SHA256SUMS"
fi
files+=("SHA256SUMS")
for file in "${files[@]}"; do
    mv -f "$work/$file" "$out/$file"
done
(cd "$out"; shasum -a 256 -c SHA256SUMS)
printf '本地发布文件位于 %s\n' "$out"
