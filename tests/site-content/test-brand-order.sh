#!/usr/bin/env bash
# ブランド名の語順の門。組み上がった public/ の .html（public/api/ と public/status/ の外）に、誤った語順の「Freedom Yield Metal」が 0 件であること。
# 正しい語順は「Metal Freedom Yield」。public/api/ は身元の文書（署名つき）なので見ない。自己試験: 誤りのある写しは落ち、対象の外にだけ誤りのある写しは通る。
# 使い方: bash tests/site-content/test-brand-order.sh [組み上がった public の dir（省略で repo の public）]
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WRONG_BRAND_ORDER="Freedom Yield Metal"
EXCLUDED_DIRS="api status"
PUBLIC_DIR="${1:-$ROOT/public}"
PASS=0; FAIL=0

# count_wrong_html <dir>: 対象の .html（除外の dir の外）に誤りが入っているファイルの数。dir が無い・html が 0 件なら "none"（空振りを緑にしない）
count_wrong_html() {
  local dir="$1" excl=() d files
  [ -d "$dir" ] || { echo none; return; }
  for d in $EXCLUDED_DIRS; do excl+=(-not -path "$dir/$d/*"); done
  files="$(find "$dir" -name '*.html' "${excl[@]}")"
  [ -n "$files" ] || { echo none; return; }
  echo "$files" | while IFS= read -r f; do grep -lF -- "$WRONG_BRAND_ORDER" "$f"; done | wc -l | tr -d ' '
}

# expect_count <name> <dir> <want 0|nonzero>
expect_count() {
  local name="$1" dir="$2" want="$3" got
  got="$(count_wrong_html "$dir")"
  if { [ "$want" = 0 ] && [ "$got" = 0 ]; } || { [ "$want" = nonzero ] && [ "$got" != 0 ] && [ "$got" != none ]; }; then
    PASS=$((PASS+1)); echo "PASS: $name"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $name (誤りのあるファイル数: $got)"
  fi
}

expect_count "組み上がった public の html に誤った語順が無い" "$PUBLIC_DIR" 0

SELF="$HERE/.tmp-brand-order"
cleanup() { rm -rf "$SELF"; }
trap cleanup EXIT
cleanup
mkdir -p "$SELF/page" "$SELF/ja/page" "$SELF/api" "$SELF/status" || exit 1
printf '<p>Metal Freedom Yield validator</p>\n' >"$SELF/page/index.html"
printf '<p>Metal Freedom Yield validator</p>\n' >"$SELF/ja/page/index.html"
expect_count "自己: 正しい語順の写しは通る" "$SELF" 0
printf '<p>%s validator</p>\n' "$WRONG_BRAND_ORDER" >"$SELF/ja/page/index.html"
expect_count "自己: 誤った語順の html があれば落ちる" "$SELF" nonzero
printf '<p>Metal Freedom Yield validator</p>\n' >"$SELF/ja/page/index.html"
printf '{"x":"%s"}\n' "$WRONG_BRAND_ORDER" >"$SELF/api/identity.json"
printf '<p>%s</p>\n' "$WRONG_BRAND_ORDER" >"$SELF/api/note.html"
printf '<p>%s</p>\n' "$WRONG_BRAND_ORDER" >"$SELF/status/index.html"
expect_count "自己: api と status の下だけの誤りは数えない" "$SELF" 0
[ "$(count_wrong_html "$SELF/nothing")" = none ] && { PASS=$((PASS+1)); echo "PASS: 自己: dir が無ければ none（空振りを緑にしない）"; } || { FAIL=$((FAIL+1)); echo "FAIL: 自己: dir が無い時の扱い"; }

cleanup
echo "brand-order: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
