#!/bin/bash
# No external calls. Simulate a broken connection and a damaged local cache.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
root="$PWD"
work=$(mktemp -d "$PWD/.build/download-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cat > curl <<'EOF'
#!/bin/bash
set -eu
echo try >> attempts
while [ "$#" -gt 1 ]; do
    if [ "$1" = -o ]; then dest=$2; break; fi
    shift
done
case "$SIMULATE" in
    error) printf 'partial' > "$dest"; exit 56 ;;
    wrong) printf 'wrong' > "$dest" ;;
    ok) printf 'checked' > "$dest" ;;
    retry) if [ "$(wc -l <attempts)" -lt 2 ]; then exit 56; else printf 'checked' > "$dest"; fi ;;
    *) exit 70 ;;
esac
EOF
chmod +x curl
export PATH="$work:$PATH"
export TOOLKIT_OFFLINE=0 SIMULATE=retry
sha=$(printf 'checked' | shasum -a 256 | cut -d' ' -f1)
request() { "$root/Scripts/fetch.sh" "fixture test.zip" "$sha" https://example.invalid/fixture 3; }
request
test "$(cat "fixture test.zip")" = checked
test "$(wc -l <attempts)" -eq 2
rm attempts
export SIMULATE=error TOOLKIT_OFFLINE=1
request
test ! -e attempts
printf 'old' > "fixture test.zip"
if request 2>/dev/null; then exit 1; fi
test ! -e attempts
test "$(cat "fixture test.zip")" = old
export TOOLKIT_OFFLINE=0 SIMULATE=wrong
if request 2>/dev/null; then exit 1; fi
test "$(cat "fixture test.zip")" = old
export SIMULATE=ok
request
test "$(cat "fixture test.zip")" = checked
mv "fixture test.zip" original
ln -s original "fixture test.zip"
if request 2>/dev/null; then exit 1; fi
test -L "fixture test.zip"
test "$(cat original)" = checked
rm "fixture test.zip"
export SIMULATE=error
if request 2>/dev/null; then exit 1; fi
test ! -e "fixture test.zip"
test -z "$(find . -name '*.download.*' -print -quit)"
echo 'PASS  verified downloads, cache repair, offline use and interrupted writes'
