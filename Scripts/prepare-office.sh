#!/bin/bash
# Stage only the complete, unmodified, Developer ID signed LibreOffice app.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/office
cd .build/office
version=26.8.4
arch=$(uname -m)
case "$arch" in
    arm64)
        base=mac/aarch64/LibreOffice_26.8.4_MacOS_aarch64.dmg
        digest=f12ba7fd6704a3c18b0db57aeccdb6b2e7f5dd324226450866ac2c5ceaf0c5ae ;;
    x86_64)
        base=mac/x86_64/LibreOffice_26.8.4_MacOS_x86-64.dmg
        digest=c0600e14f6bc3187b4edeacb770ddbfd6d63ed9f5b8ce27581e9b02e139ce946 ;;
    *) echo '不支持此架构' >&2; exit 1 ;;
esac
check_app() {
    local office=$1
    test "$(plutil -extract CFBundleShortVersionString raw "$office/Contents/Info.plist")" = "$version.1"
    lipo -verify_arch "$arch" "$office/Contents/MacOS/soffice"
    codesign --verify --deep --strict -R='anchor apple generic and identifier "org.libreoffice.script" and certificate leaf[subject.OU] = "7P5S3ZLCN7"' "$office"
    test -s "$office/Contents/Resources/LICENSE"
    test -s "$office/Contents/Resources/NOTICE"
}
if [ -d LibreOffice.app ] && [ "${1:-}" != --archives ]; then
    check_app LibreOffice.app
    exit 0
fi
image="LibreOffice-$version-$arch.dmg"
../../Scripts/fetch.sh "$image" "$digest" \
    "https://download.documentfoundation.org/libreoffice/stable/$version/$base" 600
if [ "${1:-}" = --archives ]; then
    printf '.build/office/%s\n' "$image"
    exit 0
fi
hdiutil verify "$image"
mount_dir="$(mktemp -d "$PWD/mount.XXXXXX")"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount_dir" "$PWD/$image"
trap 'hdiutil detach "$mount_dir" && rmdir "$mount_dir" 2>/dev/null || true' EXIT
staging="$(mktemp -d "$PWD/stage.XXXXXX")"
ditto "$mount_dir/LibreOffice.app" "$staging/LibreOffice.app"
check_app "$staging/LibreOffice.app"
spctl --assess --type execute -vv "$staging/LibreOffice.app"
mv "$staging/LibreOffice.app" LibreOffice.app
rmdir "$staging"
