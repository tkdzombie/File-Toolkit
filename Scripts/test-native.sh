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
clang++ "${flags[@]}" -INative Tests/StreamLimits.cpp -o "$work/streams"
export ASAN_OPTIONS='halt_on_error=1'
export UBSAN_OPTIONS='halt_on_error=1:print_stacktrace=1'
q="$PWD/.build/qpdf/bin/qpdf"
cd "$work"
./streams
"$q" --empty --pages "$qa/材料.pdf" 1 -- input.pdf
./edit list input.pdf > objects.json
./edit ink "$qa/review.pdf" 1 0 > ink
test "$(stat -f %z ink)" -gt 100000
./edit ink "$qa/nested.pdf" 0 3 > nested-ink
if ./edit ink input.pdf 0 4 >/dev/null 2>&1; then exit 1; fi
if ./edit ink input.pdf 10 0 >/dev/null 2>&1; then exit 1; fi
./edit list "$qa/art-trimmed.pdf" > art.json
grep -q '"image":' art.json
./edit list "$qa/reflow.pdf" > paragraph.json
grep -q '"em":' paragraph.json
test "$(plutil -extract 0.text raw objects.json | tr -d ' ')" = "材料清单"
./edit erase input.pdf 9,10 omitted.pdf
./edit transform input.pdf 0 changed.pdf 1 0 0 1 10 0
./edit replace input.pdf 0 imported.pdf "$qa/characters.pdf"
./edit batch input.pdf "0;9,10" batch.pdf "$qa/positioned.pdf"
if ./edit batch input.pdf "0;0" refused.pdf "$qa/positioned.pdf" 2>/dev/null; then exit 1; fi
test ! -e refused.pdf
./edit list imported.pdf > reloaded.json
./edit list "$qa/placed.pdf" > panels.json
first=$(plutil -extract 1.id raw panels.json)
second=$(plutil -extract 5.id raw panels.json)
third=$(plutil -extract 11.id raw panels.json)
test "$(plutil -extract 1.text raw panels.json | tr -d ' ')" = "材料清单"
test "$(plutil -extract 5.text raw panels.json | tr -d ' ')" = "材料清单"
test "$(plutil -extract 11.path.1 raw panels.json)" = /Cell0
./edit erase "$qa/placed.pdf" "$first,$second" panels-erased.pdf
./edit transform "$qa/placed.pdf" "$third" panels-moved.pdf 1 0 0 1 4 6
./edit batch "$qa/placed.pdf" "$first;$second" panels-updated.pdf "$qa/positioned.pdf"
./edit list panels-updated.pdf > panels-reloaded.json
if ./edit erase "$qa/placed.pdf" 0 invalid-panel.pdf 2>/dev/null; then exit 1; fi
if ./edit replace "$qa/placed.pdf" "$first,$second" invalid-panel.pdf "$qa/characters.pdf" 2>/dev/null; then exit 1; fi
test ! -e invalid-panel.pdf
./compose images "$qa/nested.pdf" > images.json
test "$(plutil -extract pages.0.images.0.height raw images.json)" = 2600
printf '0 10 20 470 620\n' > trim
./compose boxes input.pdf trim cropped.pdf
printf '3\n0 0 0 2 3 0 0.6 0.3 - 9\n第一章\n0 1 1 0 0 XYZ ~ 123 1.25 3\nOne\n0 2 1 0 0 FitR 1 10 50 88 3\nTwo\n' > chapters
./compose outline input.pdf chapters book.pdf
for invalid in '0 1 1 0 0 Fit' '0 0 1 4 0 Fit' '0 0 1 1 0 GoToR' '0 0 0 0 0 FitR 10 10 1 1' '0 0 0 0 0 -' '0 0 0 0 0 XYZ 0 1 -4'; do
    printf '1\n%s 1\nX\n' "$invalid" > wrong
    if ./compose outline input.pdf wrong bad-target.pdf 2>/dev/null; then exit 1; fi
    test ! -e bad-target.pdf
done
./compose clean "$qa/marked.pdf" cleaned.pdf
cat > review <<'PLAN'
2
0 Highlight 51dafbf8-2222-3333-4444-555555555555 1 0.8 0.03 2 6
校对
40 590 144 590 40 566 144 566
80 490 154 490 80 461 154 461
0 Underline 52dafbf8-2222-3333-4444-555555555555 0 0 1 1 0

40 590 144 590 40 566 144 566
1.3 2 41 568 143 568
PLAN
./compose review input.pdf review proof.pdf
./compose review proof.pdf review append.pdf
printf '0 Highlight edit 40 461 154 590 6 8\n校对修改了x' > extra-revision
printf '0 Highlight edit 40 461 154 590 6 6\n校对修改' > revision
printf '0 Highlight delete 40 461 154 590 6 0\n修改' > removal
./compose revise proof.pdf revision revision.pdf
./compose revise revision.pdf removal removed.pdf
for pair in 'proof.pdf extra-revision' 'proof.pdf removal' 'revision.pdf revision' 'append.pdf revision'; do
    read -r source request <<< "$pair"
    if ./compose revise "$source" "$request" rejected.pdf 2>/dev/null; then exit 1; fi
    test ! -e rejected.pdf
done
head -n 6 review > short-review
sed 's/Highlight/Unknown/g' review > bad-kind
sed 's/2 6$/2 20000/' review > bad-size
sed 's/0 Underline/4 Underline/' review > bad-page
sed 's/1.3 2 41/1.3 0 41/' review > bad-path
for invalid in short-review bad-kind bad-size bad-page bad-path; do
    if ./compose review input.pdf "$invalid" rejected.pdf 2>/dev/null; then exit 1; fi
    test ! -e rejected.pdf
done
printf '1\n980 700 2\n0 5 5 475 680 1\n1 490 5 475 680 1\n' > plan
./compose "$qa/材料.pdf" plan joined.pdf
./compose parts "$qa/capacity.pdf" 100000 sized > sized.log
test "$(wc -l < sized.log)" -eq 5
test "$(find sized -name '*.pdf' | wc -l)" -eq 5
for f in sized/*.pdf; do
    test "$(stat -f %z "$f")" -le 100000
    "$q" --check "$f" >/dev/null
done
./compose parts "$qa/capacity.pdf" 1000 small > small.log
grep -Eq '^large 0 [0-9]+$' small.log
test ! -e small/0.pdf
for invalid in 0 -1 1000000001 100a 18446744073709551616; do
    if ./compose parts input.pdf "$invalid" invalid 2>/dev/null; then exit 1; fi
    test ! -e invalid
done
if ./compose parts input.pdf 100000 sized 2>/dev/null; then exit 1; fi
./compose parts "$qa/filled.pdf" 100000000 copied-form > form.log
"$q" --check copied-form/0.pdf >/dev/null
for path in omitted.pdf changed.pdf imported.pdf batch.pdf cropped.pdf book.pdf joined.pdf cleaned.pdf proof.pdf append.pdf revision.pdf removed.pdf panels-erased.pdf panels-moved.pdf panels-updated.pdf; do
    "$q" --check "$path" >/dev/null
done
echo "PASS  ASan + UBSan on File Toolkit C++ helpers, batch edits, transforms, resources, crop, outline, layout, split limits, annotations and forms"
