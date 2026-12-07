#!/usr/bin/env bash
# tests/site-layout/test-site-layout.sh — 型・ナビ・フッター（lane W03T）。
# 試しのページ（en と ja）を site/content に作り、public/ に書かず .tmp-out へ build し、検査し、消す。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$here/.tmp-out"
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }

# slug は paper と instrument を 1 つずつ（pages.js の値）。write_page <lang> <slug> <title>
write_page() {
  printf -- '---\nslug: %s\ntitle: %s\n---\n<p>layout test</p>\n' "$2" "$3" > "$root/site/content/$1/__layout-test-$2.njk"
}
cleanup() { rm -rf "$out" "$root"/site/content/en/__layout-test-*.njk "$root"/site/content/ja/__layout-test-*.njk; }
trap cleanup EXIT
cleanup

# 1. 辞書と純関数の単体の試験
if node --test "$here/translate.test.mjs" >/dev/null 2>&1; then ok "辞書と純関数の試験"; else bad "辞書と純関数の試験"; fi

# 2. 試しのページを build（重い処理。呼ぶ側が loadavg と時刻を見る）
for s in 404 sitemap; do write_page en "$s" "Layout test"; write_page ja "$s" "レイアウトの試し"; done
if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-layout/.tmp-out" >"$here/.tmp-build.log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -5 "$here/.tmp-build.log"; fi
rm -f "$here/.tmp-build.log"

# 3. 生成物の検査
if node "$here/check-layout-output.mjs" "$out"; then ok "lang・theme・nav・footer・インライン 0"; else bad "生成物の検査"; fi

# 4. 英語のページの門
if node "$root/tests/site-lang/check-site-lang.mjs" "$out" >/dev/null 2>&1; then ok "英語のページの門（site-lang）"; else bad "英語のページの門"; fi

# 5. 後始末の後に作業ツリーが汚れていない
cleanup
if [ -z "$(git -C "$root" status --porcelain -- public site/content)" ]; then ok "public と site/content が空"; else bad "public か site/content が汚れている"; fi

echo "site-layout: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
