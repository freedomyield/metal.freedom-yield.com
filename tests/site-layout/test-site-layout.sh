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

# 試しの slug は paper の sitemap・verify（本物のページを作る lane と重ならない物。404 などの作るページの slug を使わない）。write_page <lang> <slug> <title>
# 第 4 引数は front matter に足す行（pageScript・pageStyles。無くてよい）。
# 試しのページは本物のページと同じ slug を使うので、出力先に接頭辞（test_prefix）を付けて本物の URL とぶつからないようにする。
test_prefix="__layout-test"
write_page() {
  printf -- '---\nslug: %s\ntitle: %s\n%s\neleventyComputed:\n  permalink: "/%s{{ slug | pageUrl(lang) }}"\n---\n<p>layout test</p>\n' "$2" "$3" "${4:-}" "$test_prefix" > "$root/site/content/$1/__layout-test-$2.njk"
}
cleanup() { rm -rf "$out" "$out-bad" "$here/.tmp-old-home.html" "$root"/site/content/en/__layout-test-*.njk "$root"/site/content/ja/__layout-test-*.njk; }
trap cleanup EXIT
cleanup

# 1. 辞書と純関数の単体の試験
if node --test "$here/translate.test.mjs" >/dev/null 2>&1; then ok "辞書と純関数の試験"; else bad "辞書と純関数の試験"; fi

# 2. 試しのページを build（重い処理。呼ぶ側が loadavg と時刻を見る）
assets_fm=$'pageScript: true\npageStyles: ["page-home.css", "live-status.css"]'
write_page en sitemap "Layout test" "$assets_fm"$'\ndescription: A layout test page.'; write_page ja sitemap "レイアウトの試し" "$assets_fm"$'\ndescription: レイアウトの試しのページ。'
write_page en verify "Layout test"; write_page ja verify "レイアウトの試し"
if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-layout/.tmp-out" >"$here/.tmp-build.log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -5 "$here/.tmp-build.log"; fi
rm -f "$here/.tmp-build.log"

# 3. 生成物の検査
if node "$here/check-layout-output.mjs" "$out/$test_prefix"; then ok "lang・theme・nav・footer・インライン 0"; else bad "生成物の検査"; fi

# 3b. 全てのページの head と footer が旧と同じ働き（W03H。旧のホームは作り直しの前の commit の物）
old_home_fixture="$here/fixtures/home-07f413e.html"   # 元の commit 07f413e の写し
cp "$old_home_fixture" "$here/.tmp-old-home.html"
if node "$here/check-head-footer.mjs" "$out" "$here/.tmp-old-home.html" "$test_prefix"; then ok "全ページの robots・旧の head の物・footer の外へのリンク・インライン 0"; else bad "head と footer の検査"; fi
rm -f "$here/.tmp-old-home.html"

# 4. 英語のページの門
if node "$root/tests/site-lang/check-site-lang.mjs" "$out/$test_prefix" >/dev/null 2>&1; then ok "英語のページの門（site-lang）"; else bad "英語のページの門"; fi

# 4a. 型の名で layout が選ばれる（A: pledge は上書き無しで policy・B: 型のファイルが無ければ theme）
if node "$here/check-layout-select.mjs" "$out"; then ok "layout を型の名で選ぶ（pledge=policy・型の layout 無し=theme）"; else bad "layout の選び方"; fi

# 4a2. 2 つの 11tydata に処理の写しが無い（C）。pledge の上書きも無い（3）
copies=$(grep -c "pages.find\|theme-\${" "$root/site/content/en/en.11tydata.js" "$root/site/content/ja/ja.11tydata.js" | awk -F: '{s+=$2} END{print s}')
overrides=$(grep -c "layout:" "$root/site/content/en/pledge.njk" "$root/site/content/ja/pledge.njk" | awk -F: '{s+=$2} END{print s}')
if [ "$copies" = "0" ] && [ "$overrides" = "0" ]; then ok "11tydata に写しが無い・pledge に layout の上書きが無い"; else bad "写し $copies 件・上書き $overrides 件"; fi

# 4b. ページの JS と部品の CSS の link（A）・assets の写し（C）
if node "$here/check-page-assets.mjs" "$out" "$test_prefix"; then ok "page-<slug>.js と pageStyles の link が順に在る・assets が写る"; else bad "ページの assets の検査"; fi

# 4b2. 文書の型のページ 5 つ（本物のページ。$out の build に入っている）
if node "$here/check-document-pages.mjs" "$out"; then ok "文書の型: document の layout・css の link・目次と見出しの id"; else bad "文書の型のページの検査"; fi

# 4c. pageStyles に ../ が入ったら build が止まる（B）
rm -f "$root"/site/content/en/__layout-test-*.njk "$root"/site/content/ja/__layout-test-*.njk
write_page en sitemap "Layout test" 'pageStyles: ["../x.css"]'
if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-layout/.tmp-out-bad" >"$here/.tmp-build.log" 2>&1); then bad "pageStyles に ../ で build が止まらない"; else ok "pageStyles に ../ で build が止まる"; fi
rm -f "$here/.tmp-build.log"

# 5. 後始末の後に作業ツリーが汚れていない
cleanup
if [ -z "$(git -C "$root" status --porcelain -- public site/content)" ]; then ok "public と site/content が空"; else bad "public か site/content が汚れている"; fi

echo "site-layout: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
