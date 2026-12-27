#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
if [ ! -x .build/qpdf/bin/qpdf ] || [ ! -x .build/qpdf/bin/PageComposer ] || [ ! -x .build/qpdf/bin/ContentEditor ] ||
   [ ! -e .build/qpdf/.ready ] || [ -n "$(find Native Scripts/prepare-pdf*.sh -newer .build/qpdf/.ready -print -quit)" ]; then
    Scripts/prepare-pdf.sh
fi
out=".build/ToolkitTests"
flags=(-Onone)
case "${TOOLKIT_TEST_CONFIG:-debug}" in
    release) out="$out-release"; flags=(-O -warnings-as-errors) ;;
    asan) out="$out-asan"; flags=(-Onone -g -sanitize=address) ;;
    debug) ;;
    *) echo "TOOLKIT_TEST_CONFIG must be debug, release or asan" >&2; exit 2 ;;
esac
if [ ! -x "$out" ] || [ test.sh -nt "$out" ] || [ -n "$(find Sources Tests -name '*.swift' -newer "$out" -print -quit)" ]; then
    # swiftc may emit a binary before reporting that a source file changed.
    # Publish it to the shared cache only after a successful invocation.
    scratch="$(mktemp -d .build/test.XXXXXX)"
    trap 'rm -rf "$scratch"' EXIT
    name="$(basename "$out")"
    swiftc -D TESTING -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -whole-module-optimization "${flags[@]}" \
        Sources/*.swift Tests/*.swift -o "$scratch/$name"
    # Keep Swift's matching debug symbols with a successful sanitizer build.
    if [ -d "$scratch/$name.dSYM" ]; then
        if [ -e "$out.dSYM" ] || [ -L "$out.dSYM" ]; then mv "$out.dSYM" "$scratch/previous.dSYM"; fi
        mv "$scratch/$name.dSYM" "$out.dSYM"
    fi
    mv -f "$scratch/$name" "$out"
    rm -rf "$scratch"
    trap - EXIT
fi
exec "$out" "$@"
