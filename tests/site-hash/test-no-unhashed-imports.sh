#!/usr/bin/env bash
# 門（W21B）: 出力の assets/js の全 .js に、ハッシュの無い相対の .js の文字列が 1 つも残っていないこと。
# hash-assets.mjs は import の直後の文字列しか書き換えないので、配列などに入れた "./x.js" は 404 になる。
# 使い方: test-no-unhashed-imports.sh [dir]（既定 public/assets/js。環境変数 NO_UNHASHED_DIR でも替えられる）。
# 安全な側: dir が無い・.js が 0 本・読めないファイルは FAIL。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
DIR="${1:-${NO_UNHASHED_DIR:-$ROOT/public/assets/js}}"
RELATIVE_JS_STRING='["'"'"'](\./|\.\./)[^"'"'"']*\.js["'"'"']'
HASHED_NAME='\.[0-9a-f]{8}\.js["'"'"']'

[ -d "$DIR" ] || { echo "FAIL: dir not found"; exit 1; }
# here-string・here-doc は一時ファイルを要し、作れない環境（bash 3.2 の砂場）で黙って 0 回のループになるので使わない。
# 一覧はパイプで回し、見た本数（SEEN）を find -exec の別の数え方（EXPECTED）と照らす。合わなければ FAIL。
EXPECTED="$(find "$DIR" -type f -name '*.js' -exec printf '.' \; | wc -c | tr -d ' ')"
[ "${EXPECTED:-0}" -gt 0 ] 2>/dev/null || { echo "FAIL: no .js files in dir"; exit 1; }

REPORT="$(find "$DIR" -type f -name '*.js' | sort | while IFS= read -r file; do
  echo "SEEN"
  [ -r "$file" ] || { echo "FAIL: unreadable $file"; continue; }
  grep -nEo "$RELATIVE_JS_STRING" "$file" | grep -Ev "$HASHED_NAME" | while IFS= read -r hit; do echo "FAIL: ${file#"$ROOT"/}:$hit"; done
done)"
SEEN="$(printf '%s\n' "$REPORT" | grep -c '^SEEN$')"
BAD="$(printf '%s\n' "$REPORT" | grep -c '^FAIL: ')"
printf '%s\n' "$REPORT" | grep '^FAIL: '

if [ "$SEEN" -ne "$EXPECTED" ]; then
  echo "FAIL: read $SEEN of $EXPECTED .js files"
  BAD=$((BAD+1))
fi

echo "unhashed relative .js strings: $BAD"
[ "$BAD" -eq 0 ]
