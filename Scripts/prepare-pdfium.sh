#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Chromium/8230 PDFium without V8 or XFA. Digests from
# https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium/8230
revision=8230
case "$(uname -m)" in
    arm64) arch=arm64; digest=ff40366e606f1e8fc60a1bc263794f386ec6ce0c891f714d87f2e7c38e324110 ;;
    x86_64) arch=x64; digest=2904d29403216a75542c0aa4e3a93854962f46d1ec5cbbc1dac4dd5a4c817a0d ;;
    *) echo '不支持此架构' >&2; exit 1 ;;
esac
mkdir -p .build/deps .build/qpdf/lib .build/qpdf/bin
archive=".build/deps/pdfium-$revision-$arch.tgz"
if [ ! -s "$archive" ]; then
    curl --proto '=https' --proto-redir '=https' -fSL --retry 2 --max-time 360 \
        "https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F$revision/pdfium-mac-$arch.tgz" -o "$archive.download"
    echo "$digest  $archive.download" | shasum -a 256 -c -
    mv "$archive.download" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 --check --status
sdk=$(mktemp -d .build/deps/editor.XXXXXX)
trap 'rm -rf "$sdk"' EXIT
tar -xzf "$archive" -C "$sdk" include lib/libpdfium.dylib args.gn LICENSE licenses VERSION
grep -qx 'pdf_enable_v8 = false' "$sdk/args.gn"
grep -qx 'pdf_enable_xfa = false' "$sdk/args.gn"
cp "$sdk/lib/libpdfium.dylib" .build/qpdf/lib/
mkdir -p .build/qpdf/pdfium
cp -R "$sdk/args.gn" "$sdk/LICENSE" "$sdk/licenses" "$sdk/VERSION" .build/qpdf/pdfium/
clang++ -std=c++20 -O2 -mmacosx-version-min=15.0 -Wall -Wextra -Werror \
    -isystem "$sdk/include" -isystem ".build/deps/qpdf-$1/include" \
    Native/ContentEditor.cpp .build/qpdf/lib/libqpdf.30.dylib .build/qpdf/lib/libpdfium.dylib \
    -Wl,-headerpad_max_install_names -Wl,-rpath,@loader_path/../lib -o .build/qpdf/bin/ContentEditor
