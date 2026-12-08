#!/usr/bin/env bash
# pages.js・nav.js が今の public/ の全 URL を持つことの試験。壊した写しで FAIL を見せる。
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
check="$here/check-pages-table.mjs"
work="$here/.tmp-site-data"
rm -rf "$work"; mkdir -p "$work"
trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); echo "PASS: $1"; }
ng() { fail=$((fail+1)); echo "FAIL: $1"; }

expect_pass() { # 名前 pages nav
  if node "$check" --pages "$2" --nav "$3" >/dev/null 2>&1; then ok "$1"; else ng "$1"; fi
}
expect_fail() {
  if node "$check" --pages "$2" --nav "$3" >/dev/null 2>&1; then ng "$1 (should fail)"; else ok "$1"; fi
}

# 落ちる側: 終了が 0 でなく、期待する誤りの 1 行がちょうど 1 つ出ていること（別の原因の偶然の落ちを数えない）
expect_fail_msg() { # 名前 pages nav 誤りの全文
  local out; out="$(node "$check" --pages "$2" --nav "$3" 2>&1 >/dev/null)"; local code=$?
  if [ "$code" -ne 0 ] && [ "$(printf '%s\n' "$out" | grep -Fxc -- "$4")" -eq 1 ]; then ok "$1"; else ng "$1 (want exactly one: $4)"; fi
}

P="$root/site/_data/pages.js"; N="$root/site/_data/nav.js"
expect_pass "current table passes" "$P" "$N"

# 欠け: 1 行抜く / 型・明るさ・group が外 / slug 重複 / nav に未知の slug
grep -v 'slug: "pledge"' "$P" > "$work/drop-row.js"
expect_fail "row removed (pledge)" "$work/drop-row.js" "$N"
grep -v 'slug: "home"' "$P" > "$work/drop-home.js"
expect_fail "row removed (home)" "$work/drop-home.js" "$N"
grep -v 'slug: "404"' "$P" > "$work/drop-404.js"
expect_fail "row removed (404)" "$work/drop-404.js" "$N"
sed 's/type: "policy"/type: "poster"/' "$P" > "$work/bad-type.js"
expect_fail "bad type" "$work/bad-type.js" "$N"
sed 's/theme: "paper"/theme: "dark"/' "$P" > "$work/bad-theme.js"
expect_fail "bad theme" "$work/bad-theme.js" "$N"
sed 's/group: "risk"/group: "misc"/' "$P" > "$work/bad-group.js"
expect_fail "bad group" "$work/bad-group.js" "$N"
sed 's/slug: "verify"/slug: "data"/' "$P" > "$work/dup.js"
expect_fail "duplicate slug" "$work/dup.js" "$N"
sed 's/"data", "verify"\] }/"data", "verify", "ghost"] }/' "$N" > "$work/nav-ghost.js"
expect_fail "nav slug not in table" "$P" "$work/nav-ghost.js"
# nav.footerRow（見出しの無い 1 行のリンク）も表に在る slug だけ・配列だけ
sed 's/"inquiry", "sitemap"\]/"inquiry", "sitemap", "ghost"]/' "$N" > "$work/row-ghost.js"
expect_fail_msg "footerRow slug not in table" "$P" "$work/row-ghost.js" "nav slug not in table: ghost"
sed -E 's/footerRow: \[[^]]*\]/footerRow: []/' "$N" > "$work/row-empty.js"
expect_pass "footerRow empty array passes" "$P" "$work/row-empty.js"
grep -v 'footerRow' "$N" > "$work/row-missing.js"
expect_fail_msg "footerRow missing" "$P" "$work/row-missing.js" "nav.footerRow is not an array"
sed -E 's/footerRow: \[[^]]*\]/footerRow: null/' "$N" > "$work/row-null.js"
expect_fail_msg "footerRow null" "$P" "$work/row-null.js" "nav.footerRow is not an array"
sed -E 's/footerRow: \[[^]]*\]/footerRow: "sitemap"/' "$N" > "$work/row-string.js"
expect_fail_msg "footerRow string" "$P" "$work/row-string.js" "nav.footerRow is not an array"
# 表にだけ在る URL（institutions 以外）
sed 's#/ja/pledge/#/ja/pledge-x/#' "$P" > "$work/ghost-url.js"
expect_fail "table url not in public" "$work/ghost-url.js" "$N"

# publishedOn（設計書 5.4・6.8）: 全行に在る・正しい暦の日付か null。null は常に許す（公開日は経営者が決めるまで null）
setdate() { # 名前 slug 値(JSのリテラル)  — 指定行の publishedOn を差し替えた写しを作る
  sed -E "/slug: \"$2\"/s/publishedOn: (\"[^\"]*\"|null|[0-9]+)/publishedOn: $3/" "$P" > "$work/$1.js"
}
setdate bad-date pledge '"2026-13-01"'
expect_fail "publishedOn month 13" "$work/bad-date.js" "$N"
setdate bad-day pledge '"2026-02-30"'
expect_fail "publishedOn day not in calendar" "$work/bad-day.js" "$N"
setdate bad-shape pledge '"2026-1-5"'
expect_fail "publishedOn wrong shape" "$work/bad-shape.js" "$N"
setdate bad-type-date pledge '20261201'
expect_fail "publishedOn not a string" "$work/bad-type-date.js" "$N"
sed -E '/slug: "pledge"/s/, publishedOn: null//' "$P" > "$work/no-field.js"
expect_fail "publishedOn field missing (pledge)" "$work/no-field.js" "$N"
sed -E '/slug: "home"/s/, publishedOn: null//' "$P" > "$work/no-field-home.js"
expect_fail "publishedOn field missing (home)" "$work/no-field-home.js" "$N"
setdate good-date pledge '"2026-12-01"'
expect_pass "publishedOn valid date" "$work/good-date.js" "$N"
if node "$check" --pages "$P" --nav "$N" 2>&1 | grep -q 'publishedOn'; then ng "all null passes quietly"; else ok "all null passes quietly"; fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
