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
sed 's/"sitemap"\] }/"sitemap", "ghost"] }/' "$N" > "$work/nav-ghost.js"
expect_fail "nav slug not in table" "$P" "$work/nav-ghost.js"
# 表にだけ在る URL（institutions 以外）
sed 's#/ja/pledge/#/ja/pledge-x/#' "$P" > "$work/ghost-url.js"
expect_fail "table url not in public" "$work/ghost-url.js" "$N"

# publishedOn（設計書 5.4・6.8）: 欠け・形の悪い日付・暦に無い日付で FAIL。policy 等の null は警告だけで exit 0
sed '/slug: "pledge"/s/publishedOn: null/publishedOn: "2026-13-01"/' "$P" > "$work/bad-date.js"
expect_fail "publishedOn month 13" "$work/bad-date.js" "$N"
sed '/slug: "pledge"/s/publishedOn: null/publishedOn: "2026-02-30"/' "$P" > "$work/bad-day.js"
expect_fail "publishedOn day not in calendar" "$work/bad-day.js" "$N"
sed '/slug: "pledge"/s/publishedOn: null/publishedOn: "2026-1-5"/' "$P" > "$work/bad-shape.js"
expect_fail "publishedOn wrong shape" "$work/bad-shape.js" "$N"
sed '/slug: "pledge"/s/publishedOn: null/publishedOn: 20261201/' "$P" > "$work/bad-type-date.js"
expect_fail "publishedOn not a string" "$work/bad-type-date.js" "$N"
sed '/slug: "pledge"/s/, publishedOn: null//' "$P" > "$work/no-field.js"
expect_fail "publishedOn field missing (pledge)" "$work/no-field.js" "$N"
sed '/slug: "home"/s/, publishedOn: null//' "$P" > "$work/no-field-home.js"
expect_fail "publishedOn field missing (home)" "$work/no-field-home.js" "$N"
sed '/slug: "pledge"/s/publishedOn: null/publishedOn: "2026-12-01"/' "$P" > "$work/good-date.js"
expect_pass "publishedOn valid date" "$work/good-date.js" "$N"
if node "$check" --pages "$work/good-date.js" --nav "$N" 2>&1 | grep -q '^warn: publishedOn is null: pledge$'; then ng "no warning after date set (pledge)"; else ok "no warning after date set (pledge)"; fi
if node "$check" --pages "$P" --nav "$N" 2>&1 | grep -q '^warn: publishedOn is null: pledge$'; then ok "warn line for policy row with null"; else ng "warn line for policy row with null"; fi
if node "$check" --pages "$P" --nav "$N" 2>&1 | grep -q 'warn: publishedOn is null: home'; then ng "no warn for home (type home)"; else ok "no warn for home (type home)"; fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
