#!/bin/bash
# Run against a built, extracted or installed bundle. No user input files.
set -euo pipefail
root="$(cd "$1" && pwd -P)"
variant=$2
# Launch Services can add the test copy to Open With when it runs --self-check.
# Only clean this project's build outputs, never an installed app or a symlink to one.
build="$(cd "$(dirname "$0")/.." && pwd -P)/.build"
unregister_test_copy() {
    local registrar=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    if [ -x "$registrar" ]; then
        "$registrar" -u "$root" >/dev/null 2>&1 || true
    fi
}
arch="$(uname -m)"
contents="$root/Contents"
bin="$contents/MacOS/FileToolkit"
office="$contents/Helpers/LibreOffice.app"
plutil -lint "$contents/Info.plist"
test "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" = local.filetoolkit.mac
test "$(plutil -extract CFBundleName raw "$contents/Info.plist")" = 'File Toolkit'
case "$root" in
    "$build/File Toolkit.app"|"$build/portable/File Toolkit.app"|"$build"/release.??????/lite/"File Toolkit.app"|"$build"/release.??????/full/"File Toolkit.app")
        trap unregister_test_copy EXIT ;;
esac
codesign --verify --strict --deep "$root"
for item in "$bin" "$contents/Helpers/qpdf" "$contents/Helpers/PageComposer" "$contents/Helpers/ContentEditor" \
            "$contents/Frameworks/libqpdf.30.dylib" "$contents/Frameworks/libpdfium.dylib"; do
    lipo -verify_arch "$arch" "$item"
    links="$(otool -L "$item" | tail -n +2 | awk '{print $1}')"
    while IFS= read -r lib; do
        case "$lib" in
            /System/Library/*|/usr/lib/*) ;;
            @rpath/*) test -r "$contents/Frameworks/$(basename "$lib")" ;;
            *) echo "意外的动态库路径 $lib" >&2; exit 1 ;;
        esac
    done <<< "$links"
done
test -s "$contents/Resources/Notices/qpdf-LICENSE.txt"
test -s "$contents/Resources/Notices/pdfium/licenses/pdfium.txt"
test -s "$contents/Resources/Notices/Unicode-Radicals.txt"
test -s "$contents/Resources/AppIcon.icns"
cd "$(getconf DARWIN_USER_TEMP_DIR)"
case "$variant" in
    full)
        codesign --verify --strict --deep -R='anchor apple generic and identifier "org.libreoffice.script" and certificate leaf[subject.OU] = "7P5S3ZLCN7"' "$office"
        test -s "$office/Contents/Resources/LICENSE"
        check="$("$bin" --self-check --require-bundled-office)" ;;
    lite)
        test ! -e "$office"
        check="$("$bin" --self-check)" ;;
    *) echo "请指定 full 或 lite" >&2; exit 2 ;;
esac
printf '%s\n' "$check"
for feature in '文字批注' '文档瘦身' '混合提图' '组合导出' '原格式合并、拆分'; do
    grep -Fq "$feature" <<< "$check" || { echo "缺少自检项目 $feature" >&2; exit 1; }
done
