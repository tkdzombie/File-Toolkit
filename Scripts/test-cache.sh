#!/bin/bash
# Simulate a compiler that creates the executable, then reports an error.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
temporary="$(mktemp -d "$PWD/.build/cache-check.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
cp test.sh "$temporary/"
mkdir "$temporary/Scripts"
cp Scripts/test-layout.sh "$temporary/Scripts/"
cd "$temporary"
mkdir -p mock Sources Native Tests .build/qpdf/bin .build/qa-test
touch Scripts/prepare-pdf.sh Scripts/RenderSnapshots.swift Sources/View.swift Tests/Sample.swift .build/qa-test/native.docx
printf '%s' "$PWD/.build/qa-test" > .build/current-qa
for f in qpdf PageComposer ContentEditor; do
    printf '#!/bin/bash\nexit 42\n' > ".build/qpdf/bin/$f"
    chmod +x ".build/qpdf/bin/$f"
done
touch .build/qpdf/.ready
cat > mock/swiftc <<'COMPILER'
#!/bin/bash
set -eu
while [ "$1" != "-o" ]; do shift; done
echo 'compiled' >> calls
printf '#!/bin/bash\nexit 0\n' > "$2"
chmod +x "$2"
case "$2" in
    *-asan) mkdir "$2.dSYM"; printf '%s' "$SIMULATED_EXIT" > "$2.dSYM/version" ;;
esac
exit "$SIMULATED_EXIT"
COMPILER
chmod +x mock/swiftc
export PATH="$PWD/mock:$PATH"
for script in ./test.sh Scripts/test-layout.sh; do
    : > calls
    if SIMULATED_EXIT=1 "$script" >/dev/null; then exit 1; fi
    SIMULATED_EXIT=0 "$script" >/dev/null
    SIMULATED_EXIT=0 "$script" >/dev/null
    test "$(wc -l < calls)" -eq 2
done
SIMULATED_EXIT=0 TOOLKIT_TEST_CONFIG=asan ./test.sh
symbols=.build/ToolkitTests-asan.dSYM
test "$(cat "$symbols/version")" = 0
printf 'old' > "$symbols/version"
touch Sources/View.swift
if SIMULATED_EXIT=1 TOOLKIT_TEST_CONFIG=asan ./test.sh; then exit 1; fi
test "$(cat "$symbols/version")" = old
SIMULATED_EXIT=0 TOOLKIT_TEST_CONFIG=asan ./test.sh
test "$(cat "$symbols/version")" = 0
echo "PASS  failed builds never replace test or layout executables, successful builds are reused"
