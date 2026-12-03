#!/usr/bin/env bash
# tests/site-lang/test-site-lang.sh — 英語のページの門 check-site-lang.mjs を fixtures だけで試す。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${SITE_LANG_CHECKER:-$here/check-site-lang.mjs}"
fixtures="$here/fixtures"
pass=0; fail=0

# expect <名前> <期待する exit 0|1> <dir> [出力に含むべき語]
expect() {
  local name="$1" want="$2" dir="$3" needle="${4:-}" out rc
  out="$(node "$checker" "$dir" 2>&1)"; rc=$?
  if [ "$rc" -ne "$want" ]; then
    echo "FAIL: $name (exit $rc, want $want)"; fail=$((fail+1)); return
  fi
  if [ -n "$needle" ] && ! grep -q -- "$needle" <<<"$out"; then
    echo "FAIL: $name (出力に '$needle' が無い)"; fail=$((fail+1)); return
  fi
  echo "PASS: $name"; pass=$((pass+1))
}

expect "正しい写しは通る（ja/・status/・api/ の日本語は除く）" 0 "$fixtures/good"
expect "注釈の中だけの日本語は通る" 0 "$fixtures/comment-only"
expect "ja/ の下だけに日本語がある写しは通る" 0 "$fixtures/ja-only"
expect "英語のページに漢字（詳細）があれば落ちる" 1 "$fixtures/kanji" "kanji/index.html:9"
expect "属性の値のかなで落ちる" 1 "$fixtures/kana-attr" "kana-attr/index.html:9"
expect "details の直後が summary でなければ落ちる" 1 "$fixtures/nosummary" "nosummary/index.html:5"
expect "存在しない dir は落ちる（安全側）" 1 "$fixtures/does-not-exist"
mkdir -p "$here/.tmp-empty"
expect "html が 1 枚も無い dir は落ちる（安全側）" 1 "$here/.tmp-empty"
rmdir "$here/.tmp-empty"
# 読めないファイルは落ちる（root では chmod が効かないので飛ばす）
if [ "$(id -u)" -ne 0 ]; then
  mkdir -p "$here/.tmp-unreadable"; cp "$fixtures/good/index.html" "$here/.tmp-unreadable/index.html"
  chmod 000 "$here/.tmp-unreadable/index.html"
  expect "読めないファイルは落ちる（安全側）" 1 "$here/.tmp-unreadable"
  chmod 644 "$here/.tmp-unreadable/index.html"; rm -rf "$here/.tmp-unreadable"
fi

echo "site-lang: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
