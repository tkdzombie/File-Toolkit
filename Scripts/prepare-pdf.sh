#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Digests from https://github.com/qpdf/qpdf/releases/tag/v12.4.4
version=12.4.4
arch=$(uname -m)
case "$arch" in
    arm64) digest=135c637c7219a18d246360b31c4fde0d6bafb618efab39a19e9fa205bdfad1eb ;;
    x86_64) digest=4f0619fcb8acf8554034b1d7bfc9fd569cdca89d93beb393f257d88fba0e8472 ;;
    *) echo '此架构没有可用的 qpdf 构建版本' >&2; exit 1 ;;
esac
mkdir -p .build/deps
archive=".build/deps/qpdf-$version-$arch.zip"
if [ ! -s "$archive" ]; then
    curl --proto '=https' --proto-redir '=https' -fSL --retry 2 --max-time 180 \
        "https://github.com/qpdf/qpdf/releases/download/v$version/qpdf-$version-bin-macos-$arch.zip" -o "$archive.download"
    mv "$archive.download" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 --check --status
unzip -oq "$archive" bin/qpdf lib/libqpdf.30.4.4.dylib lib/libqpdf.30.dylib -d .build/qpdf
.build/qpdf/bin/qpdf --version | head -1
headers=".build/deps/qpdf-$version.tar.gz"
if [ ! -s "$headers" ]; then
    curl --proto '=https' --proto-redir '=https' -fSL --retry 2 --max-time 180 \
       "https://github.com/qpdf/qpdf/releases/download/v$version/qpdf-$version.tar.gz" -o "$headers.download"
    mv "$headers.download" "$headers"
fi
echo "a01a144904e591f075ffb9e9e559efb52996279badd88ac46d662d3bbc5e36ef  $headers" | shasum -a 256 --check --status
tar -xzf "$headers" -C .build/deps "qpdf-$version/include/qpdf"
clang++ -std=c++20 -O2 -mmacosx-version-min=15.0 -Wall -Wextra -Werror -isystem ".build/deps/qpdf-$version/include" \
    Native/PageComposer.cpp .build/qpdf/lib/libqpdf.30.dylib -Wl,-rpath,@loader_path/../lib -o .build/qpdf/bin/PageComposer
Scripts/prepare-pdfium.sh "$version"
touch .build/qpdf/.ready
