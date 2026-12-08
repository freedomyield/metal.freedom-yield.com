#!/usr/bin/env bash
# check-site-content.mjs の試験（開示の文を書き換えていない門）と、移したページ（CONTENT_PAGES）を build して照らす確かめ。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CHECK="$ROOT/tests/site-content/check-site-content.mjs"
FX="$HERE/fixtures"
PASS=0; FAIL=0

# expect <name> <expected exit 0|1> <args...>
expect() {
  local name="$1" want="$2"; shift 2
  local out code
  out="$(node "$CHECK" "$@" 2>&1)"; code=$?
  if [ "$code" -eq "$want" ]; then PASS=$((PASS+1)); echo "PASS: $name"
  else FAIL=$((FAIL+1)); echo "FAIL: $name (exit $code, want $want)"; echo "$out" | head -5; fi
}

expect "same pages pass"                         0 --old "$FX/old" --new "$FX/new-same" --changed "$FX/changed-text-empty.json"
expect "one sentence changed fails"              1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-empty.json"
expect "changed sentence listed in table passes" 0 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-edited.json"
expect "table entry for another page fails"      1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-wrong-page.json"
expect "table entry whose new is absent fails"   1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-wrong-new.json"
expect "reordered blocks fail"                   1 --old "$FX/old" --new "$FX/new-reordered" --changed "$FX/changed-text-empty.json"
expect "old without main fails"                  1 --old "$FX/old-nomain" --new "$FX/new-same" --changed "$FX/changed-text-empty.json"
expect "new page missing fails"                  1 --old "$FX/old" --new "$FX/new-missing-page" --changed "$FX/changed-text-empty.json"
expect "new page without main fails"             1 --old "$FX/old" --new "$FX/new-nomain" --changed "$FX/changed-text-empty.json"
expect "--pages limits to the named slug"        0 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-empty.json" --pages other
expect "--pages matching no page fails"          1 --old "$FX/old" --new "$FX/new-same" --changed "$FX/changed-text-empty.json" --pages nothing-else
expect "--pages names the slug (both langs)"     1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-empty.json" --pages pledge
expect "nav and aside in the old main are not body text" 0 --old "$FX/old-nav" --new "$FX/new-same" --changed "$FX/changed-text-empty.json"
expect "body text moved into a nav fails"         1 --old "$FX/old-en-only" --new "$FX/new-text-in-nav" --changed "$FX/changed-text-empty.json"
expect "body text moved into an aside fails"      1 --old "$FX/old-en-only" --new "$FX/new-text-in-aside" --changed "$FX/changed-text-empty.json"
expect "a source line break is not a block break" 1 --old "$FX/old-wrapped" --new "$FX/new-split-sentence" --changed "$FX/changed-text-empty.json"
expect "words added before an old block fail"    1 --old "$FX/old" --new "$FX/new-prefix-words" --changed "$FX/changed-text-empty.json" --pages pledge
expect "words added after an old block fail"     1 --old "$FX/old" --new "$FX/new-suffix-words" --changed "$FX/changed-text-empty.json" --pages pledge
expect "words added before a table pair new side fail" 1 --old "$FX/old" --new "$FX/new-edited-prefixed" --changed "$FX/changed-text-edited.json" --pages pledge

expect "shipped changed-text.json parses (public against itself)" 0 --old "$ROOT/public" --new "$ROOT/public"

# 移したページ（後の lane はここに slug を足す）。元の HTML は repo の中の固定の写し（fixtures/old-07f413e）から読む（過去の commit に頼らない）。
CONTENT_PAGES="pledge commitments decommission continuity jurisdiction risk-disclosure security-posture subnet-pilot reference-architecture about-metal inquiry data verify sitemap subnet-readiness selection-evidence incidents"
OLD_FIXTURE_DIR="$HERE/fixtures/old-07f413e"   # 元の commit 07f413e の写し（fixtures/old-07f413e/README.txt）
# 刻印のアカウント名は公開の repo の tests/ に置けない（憲法 6 章 #4）。fixtures の検証のページでは架空の名に置き換えてあるので、
# 比べる前に、生成した側の「<12 字>@anchor」も同じ架空の名にそろえる（名前の値は試験にも書かない。形だけで探す）。
export ANCHOR_FAKE_NAME="fakeanchor12"
OLD_DIR="$HERE/.tmp-old"
OUT_DIR="$HERE/.tmp-out"
cleanup() { rm -rf "$OLD_DIR" "$OUT_DIR" "$HERE/.tmp-build.log"; }
trap cleanup EXIT
cleanup

# write_old_page <slug>: en と ja の元の HTML を fixtures から .tmp-old に写す（無ければ止まる）
write_old_page() {
  local rel
  for rel in "$1" "ja/$1"; do
    mkdir -p "$OLD_DIR/$rel"
    cp "$OLD_FIXTURE_DIR/$rel/index.html" "$OLD_DIR/$rel/index.html" || exit 1
  done
}
for slug in $CONTENT_PAGES; do write_old_page "$slug"; done

# 重い処理（build）。呼ぶ側が loadavg と時刻を見る。public/ には書かない。
if (cd "$ROOT" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-content/.tmp-out" >"$HERE/.tmp-build.log" 2>&1); then
  PASS=$((PASS+1)); echo "PASS: build"
else
  FAIL=$((FAIL+1)); echo "FAIL: build"; tail -5 "$HERE/.tmp-build.log"
fi

for rel in verify ja/verify; do
  perl -pi -e 's/\b[a-z1-5]{12}\@anchor\b/$ENV{ANCHOR_FAKE_NAME}\@anchor/g' "$OUT_DIR/$rel/index.html"
done
pages_csv="$(echo $CONTENT_PAGES | tr ' ' ',')"
expect "moved pages keep every old block in order" 0 --old "$OLD_DIR" --new "$OUT_DIR" --pages "$pages_csv"

# 生成物の決まり: 英語のページの門（移した英語のページの dir ごと）・インラインの style/script が無い
lang_fails=0
for slug in $CONTENT_PAGES; do
  node "$ROOT/tests/site-lang/check-site-lang.mjs" "$OUT_DIR/$slug" >/dev/null 2>&1 || { lang_fails=$((lang_fails+1)); echo "  site-lang: $slug"; }
done
if [ "$lang_fails" -eq 0 ]; then PASS=$((PASS+1)); echo "PASS: site-lang gate on the moved English pages"; else FAIL=$((FAIL+1)); echo "FAIL: site-lang gate on the moved English pages"; fi
inline_hits=0
for slug in $CONTENT_PAGES; do
  for rel in "$slug" "ja/$slug"; do
    if ! node -e '
      const html = require("node:fs").readFileSync(process.argv[1], "utf8");
      const bad = /<[^>]*\sstyle=/i.test(html) || /<style\b/i.test(html) || /<script(?![^>]*\bsrc=)[^>]*>/i.test(html);
      process.exit(bad ? 1 : 0);' "$OUT_DIR/$rel/index.html" 2>/dev/null; then
      inline_hits=$((inline_hits+1)); echo "  inline or missing: $rel"
    fi
  done
done
if [ "$inline_hits" -eq 0 ]; then PASS=$((PASS+1)); echo "PASS: no inline style or script"; else FAIL=$((FAIL+1)); echo "FAIL: inline style or script"; fi

if node "$ROOT/scripts/site/check-css-vars.mjs" >/dev/null 2>&1; then
  PASS=$((PASS+1)); echo "PASS: css variables are defined"
else
  FAIL=$((FAIL+1)); echo "FAIL: css variables are defined"
fi

cleanup
if [ -z "$(git -C "$ROOT" status --porcelain -- public)" ] && [ ! -e "$OUT_DIR" ] && [ ! -e "$OLD_DIR" ]; then
  PASS=$((PASS+1)); echo "PASS: public and temp dirs are clean"
else
  FAIL=$((FAIL+1)); echo "FAIL: public or temp dirs are dirty"
fi

echo "site-content: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
