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

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
