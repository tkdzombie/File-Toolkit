#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test -s .build/current-qa || { echo '先运行 TOOLKIT_SAMPLES=1 ./test.sh samples' >&2; exit 1; }
qa="$(cat .build/current-qa)"
test "$(dirname "$qa")" = "$PWD/.build"
case "$(basename "$qa")" in qa-*) ;; *) exit 1 ;; esac
test -f "$qa/native.docx"
if [ ! -x .build/RenderSnapshots ] || [ "$0" -nt .build/RenderSnapshots ] || [ Scripts/RenderSnapshots.swift -nt .build/RenderSnapshots ] ||
   [ -n "$(find Sources -name '*.swift' -newer .build/RenderSnapshots -print -quit)" ]; then
    stage="$(mktemp -d .build/render.XXXXXX)"
    trap 'rm -rf "$stage"' EXIT
    swiftc -D TESTING -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -whole-module-optimization \
        -Onone -warnings-as-errors Sources/*.swift Scripts/RenderSnapshots.swift -o "$stage/RenderSnapshots"
    mv -f "$stage/RenderSnapshots" .build/RenderSnapshots
    rmdir "$stage"
    trap - EXIT
fi
output="$(mktemp -d "$PWD/.build/UI.XXXXXX")"
echo "$output"
.build/RenderSnapshots "$output" "$qa"
printf '%s\n' "$output" > .build/current-ui
