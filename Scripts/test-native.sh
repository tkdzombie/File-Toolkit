#!/bin/bash
# Exercise the two C++ helpers with sanitizer builds and synthetic samples.
set -euo pipefail
cd "$(dirname "$0")/.."
test -s .build/current-qa || { echo '先运行 TOOLKIT_SAMPLES=1 ./test.sh samples' >&2; exit 1; }
qa="$(cat .build/current-qa)"
test "$(dirname "$qa")" = "$PWD/.build"
case "$(basename "$qa")" in qa-*) ;; *) exit 1 ;; esac
Scripts/prepare-pdf.sh
work="$(mktemp -d "$PWD/.build/native-check.XXXXXX")"
trap 'rm -rf "$work"' EXIT
case "$(uname -m)" in arm64) arch=arm64 ;; x86_64) arch=x64 ;; *) exit 1 ;; esac
tar -xzf ".build/deps/pdfium-8230-$arch.tgz" -C "$work" include
flags=(-std=c++20 -g -O1 -Wall -Wextra -Werror -mmacosx-version-min=15.0
       -fsanitize=address,undefined -fno-sanitize-recover=all
       -isystem .build/deps/qpdf-12.4.4/include -isystem "$work/include"
       .build/qpdf/lib/libqpdf.30.dylib "-Wl,-rpath,@loader_path/../qpdf/lib")
clang++ "${flags[@]}" Native/PageComposer.cpp -o "$work/compose"
clang++ "${flags[@]}" Native/ContentEditor.cpp .build/qpdf/lib/libpdfium.dylib -o "$work/edit"
export ASAN_OPTIONS='halt_on_error=1'
export UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1'
q="$PWD/.build/qpdf/bin/qpdf"
cd "$work"
"$q" --empty --pages "$qa/材料.pdf" 1 -- input.pdf
./edit list input.pdf > objects.json
test "$(plutil -extract 0.text raw objects.json | tr -d ' ')" = "材料清单"
./edit erase input.pdf 9,10 omitted.pdf
./edit transform input.pdf 0 changed.pdf 1 0 0 1 10 0
./edit replace input.pdf 0 imported.pdf "$qa/characters.pdf"
./edit batch input.pdf "0;9,10" batch.pdf "$qa/positioned.pdf"
if ./edit batch input.pdf "0;0" refused.pdf "$qa/positioned.pdf" 2>/dev/null; then exit 1; fi
test ! -e refused.pdf
./edit list imported.pdf > reloaded.json
./compose images "$qa/nested.pdf" > images.json
test "$(plutil -extract pages.0.images.0.height raw images.json)" = 2600
printf '0 10 20 470 620\n' > trim
./compose boxes input.pdf trim cropped.pdf
printf '0 第一章\n' > chapters
./compose outline input.pdf chapters book.pdf
printf '1\n980 700 2\n0 5 5 475 680 1\n1 490 5 475 680 1\n' > plan
./compose "$qa/材料.pdf" plan joined.pdf
for path in omitted.pdf changed.pdf imported.pdf batch.pdf cropped.pdf book.pdf joined.pdf; do
    "$q" --check "$path" >/dev/null
done
echo "PASS  ASan + UBSan on File Toolkit C++ helpers, object ranges, transforms, resource import, images, crop, outline and layout"
