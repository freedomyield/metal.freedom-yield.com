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
FILES="$(find "$DIR" -type f -name '*.js' | sort)"
[ -n "$FILES" ] || { echo "FAIL: no .js files in dir"; exit 1; }

BAD=0
while IFS= read -r file; do
  [ -r "$file" ] || { echo "FAIL: unreadable $file"; BAD=$((BAD+1)); continue; }
  hits="$(grep -nEo "$RELATIVE_JS_STRING" "$file" | grep -Ev "$HASHED_NAME" || true)"
  [ -z "$hits" ] && continue
  while IFS= read -r hit; do echo "FAIL: ${file#"$ROOT"/}:$hit"; BAD=$((BAD+1)); done <<< "$hits"
done <<< "$FILES"

echo "unhashed relative .js strings: $BAD"
[ "$BAD" -eq 0 ]
