#!/usr/bin/env bash
# build-sw.mjs の試験。fixture の dir を .tmp-run/ に作って走らせる（public/ には触れない）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${BUILD_SW_SCRIPT:-$ROOT/scripts/site/build-sw.mjs}"
RUN="$HERE/.tmp-run"
FAILS=0; PASSES=0
pass() { PASSES=$((PASSES+1)); echo "PASS: $1"; }
fail() { FAILS=$((FAILS+1)); echo "FAIL: $1"; }
cleanup() { rm -rf "$RUN"; }
trap cleanup EXIT

# fixture: pages.js の全ページの URL を HTML にし、ハッシュの名の css・js・woff2 と固定の物を置く
fresh() {
  rm -rf "$RUN"; mkdir -p "$RUN/assets/css" "$RUN/assets/js/i18n" "$RUN/assets/js/vendor"
  node -e '
    import("'"$ROOT"'/site/_data/pages.js").then((m) => {
      const fs = require("node:fs"); const path = require("node:path");
      for (const p of m.default) for (const url of [p.urlEn, p.urlJa]) {
        const rel = url.endsWith("/") ? url + "index.html" : url;
        const file = path.join(process.argv[1], rel);
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, "<html>" + url + "</html>");
      }
    });' "$RUN"
  echo "a{}" > "$RUN/assets/css/site.aaaaaaaa.css"
  echo "b{}" > "$RUN/assets/css/fonts.bbbbbbbb.css"
  echo "export const x=1;" > "$RUN/assets/js/main.cccccccc.js"
  echo "export const y=1;" > "$RUN/assets/js/i18n/en.dddddddd.js"
  echo "vendor" > "$RUN/assets/js/vendor/three.module.min.js"
  for f in logo.svg icon-192.png icon-512.png apple-touch-icon.png; do echo "$f" > "$RUN/assets/$f"; done
  echo "{}" > "$RUN/manifest.json"
}
run() { node "$SCRIPT" "$RUN" >"$RUN/../.tmp-out.txt" 2>&1; }

# (A) sw.js が作られ、ハッシュの名と全ページが在り、vendor は入らない
fresh; run; rc=$?
SW="$RUN/sw.js"
if [ $rc -eq 0 ] && [ -f "$SW" ] \
  && grep -q '"/assets/css/site.aaaaaaaa.css"' "$SW" && grep -q '"/assets/js/i18n/en.dddddddd.js"' "$SW" \
  && grep -q '"/manifest.json"' "$SW" \
  && grep -q '"/ja/institutions/"' "$SW" && grep -q '"/"' "$SW" \
  && ! grep -q 'vendor' "$SW"; then pass "sw.js lists hashed assets and every page"; else fail "sw.js lists hashed assets and every page"; fi

# (G) 事前に読む一覧に /assets/fonts/ が 0 件（自前の書体は無い）。fonts の dir が無くても exit 0
grep -c '/assets/fonts/' "$SW" | grep -q '^0$' && [ $rc -eq 0 ] && pass "no font in the precache list" || fail "no font in the precache list"

# (F) 404 のページは一覧に入らない
grep -q '404.html' "$SW" && fail "404 pages not precached" || pass "404 pages not precached"

# (B) 2 回流して同じ出力
cp "$SW" "$RUN/../.tmp-first.js"; run; cmp -s "$SW" "$RUN/../.tmp-first.js" && pass "same input gives same output" || fail "same input gives same output"

# (C) 1 つの中身を変えると CACHE_VERSION が変わる
V1="$(grep -o 'CACHE_VERSION = "[^"]*"' "$SW")"
echo "export const x=2;" > "$RUN/assets/js/main.cccccccc.js"; run
V2="$(grep -o 'CACHE_VERSION = "[^"]*"' "$SW")"
[ -n "$V1" ] && [ -n "$V2" ] && [ "$V1" != "$V2" ] && pass "CACHE_VERSION changes with content" || fail "CACHE_VERSION changes with content"

# (D) network-only の行
if grep -q '/status/' "$SW" && grep -q '/api/watch-status.json' "$SW" && grep -q '/api/known-outages.json' "$SW" \
  && grep -q 'no-store' "$SW" && grep -q '/api/validator.json' "$SW"; then pass "network-only and network-first rules present"; else fail "network-only and network-first rules present"; fi

# (E) 一覧のファイルが無い時は exit 1（固定の物・ページ・ハッシュの名の 3 通り）
for victim in assets/icon-192.png ja/about-metal/index.html manifest.json; do
  fresh; rm "$RUN/$victim"; run; rc=$?
  [ $rc -eq 1 ] && pass "missing $victim exits 1" || fail "missing $victim exits 1"
done
# ハッシュの名の css が 1 つも無い時も exit 1
fresh; rm "$RUN"/assets/css/*.css; run; rc=$?
[ $rc -eq 1 ] && pass "no hashed css exits 1" || fail "no hashed css exits 1"
# ハッシュの名の js が 1 つも無い（hash-assets を飛ばした）時も exit 1
fresh; mv "$RUN/assets/js/main.cccccccc.js" "$RUN/assets/js/main.js"; rm "$RUN/assets/js/i18n/en.dddddddd.js"; run; rc=$?
[ $rc -eq 1 ] && pass "no hashed js exits 1" || fail "no hashed js exits 1"
# 引数なしは exit 2
node "$SCRIPT" >/dev/null 2>&1; [ $? -eq 2 ] && pass "no argument exits 2" || fail "no argument exits 2"

# 組み上がった public/sw.js: ページはネットが先・ネットが無い時は保存・ハッシュ付きの物は保存が先
node --test "$HERE/sw-navigate.test.mjs" >/dev/null 2>&1 && pass "pages are network-first, assets cache-first (public/sw.js)" || fail "pages are network-first, assets cache-first (public/sw.js)"

rm -f "$HERE/.tmp-out.txt" "$HERE/.tmp-first.js"
echo "PASS=$PASSES FAIL=$FAILS"
[ "$FAILS" -eq 0 ]
