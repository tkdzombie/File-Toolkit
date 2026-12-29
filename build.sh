#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Scripts/prepare-pdf.sh
destination=".build/File Toolkit.app"
flags=(-O -warnings-as-errors)
identifier=local.filetoolkit.mac
case "${1:-}" in
    --debug)
        destination=".build/debug/File Toolkit.app"
        flags=(-Onone -D DEBUG)
        identifier=local.filetoolkit.debug ;;
    --portable)
        destination=".build/portable/File Toolkit.app"
        Scripts/prepare-office.sh ;;
    "") ;;
    *) echo "Usage: ./build.sh [--debug|--portable]" >&2; exit 2 ;;
esac
stage=$(mktemp -d .build/compile.XXXXXX)
trap 'rm -rf "$stage"' EXIT
out="$stage/File Toolkit.app"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
mkdir -p "$out/Contents/Helpers" "$out/Contents/Frameworks" "$out/Contents/Resources/Notices"
cp Resources/Notices/* "$out/Contents/Resources/Notices/"
cp -R .build/qpdf/pdfium "$out/Contents/Resources/Notices/"
if [ "${1:-}" = --portable ]; then
    ditto .build/office/LibreOffice.app "$out/Contents/Helpers/LibreOffice.app"
fi
helper="$out/Contents/Helpers/qpdf"
library="$out/Contents/Frameworks/libqpdf.30.dylib"
cp .build/qpdf/bin/qpdf "$helper"
cp .build/qpdf/bin/PageComposer "$out/Contents/Helpers/PageComposer"
cp .build/qpdf/bin/ContentEditor "$out/Contents/Helpers/ContentEditor"
cp .build/qpdf/lib/libqpdf.30.4.4.dylib "$library"
cp .build/qpdf/lib/libpdfium.dylib "$out/Contents/Frameworks/"
codesign --force --sign - "$out/Contents/Frameworks/libpdfium.dylib"
codesign --force --sign - "$library"
for tool in "$helper" "$out/Contents/Helpers/PageComposer" "$out/Contents/Helpers/ContentEditor"; do
    codesign --remove-signature "$tool"
    install_name_tool -rpath '@loader_path/../lib' '@loader_path/../Frameworks' "$tool"
    codesign --force --sign - "$tool"
done
"$helper" --version
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$out/Contents/"
plutil -replace CFBundleIdentifier -string "$identifier" "$out/Contents/Info.plist"
if [ "${1:-}" = --debug ]; then
    # Test installations must not appear next to the user's installed app
    # in Finder's Open With menu. In-app drag and drop still works.
    plutil -remove CFBundleDocumentTypes "$out/Contents/Info.plist"
fi
if [ ! -e Resources/AppIcon.icns ]; then swift Scripts/Icon.swift; fi
cp Resources/AppIcon.icns "$out/Contents/Resources/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" "${flags[@]}" -whole-module-optimization \
    Sources/*.swift -o "$out/Contents/MacOS/FileToolkit"
codesign --force --sign - --identifier "$identifier" "$out"
codesign --verify --deep --strict "$out"
mkdir -p "$(dirname "$destination")"
if [ -e "$destination" ]; then mv "$destination" "$stage/old.app"; fi
mv "$out" "$destination"
printf '已生成 %s/%s\n' "$PWD" "$destination"
