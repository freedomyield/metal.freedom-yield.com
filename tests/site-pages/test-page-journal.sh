#!/usr/bin/env bash
# tests/site-pages/test-page-journal.sh — 運用の記録のページ（/journal/・/ja/journal/。lane W10J）。
# build して生成物を照らし、入口の JS の試験（page-journal.test.mjs）を流す。出力は dir の下の .tmp-journal-out（最後に消す）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$here/.tmp-journal-out"
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }
cleanup() { rm -rf "$out" "$here/.tmp-build.log"; }
trap cleanup EXIT
cleanup

# 1. 入口の JS の試験
if node --test "$here/page-journal.test.mjs" >/dev/null 2>&1; then ok "入口の JS の試験"; else bad "入口の JS の試験"; fi

# 2. build（重い処理。呼ぶ側が loadavg と時刻を見る）
if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-pages/.tmp-journal-out" >"$here/.tmp-build.log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -5 "$here/.tmp-build.log"; fi

# 3. 生成物の検査（en と ja）
styles=(live-status.css day-strip.css home-art-record.css journal.css source-drawer.css page-journal.css)
selectors="$(cd "$root" && node --input-type=module -e 'import { JOURNAL_SELECTORS } from "./site/assets/js/page-journal.js"; console.log(Object.values(JOURNAL_SELECTORS).join("\n"))')"
for lang in en ja; do
  if [ "$lang" = en ]; then page="$out/journal/index.html"; else page="$out/ja/journal/index.html"; fi
  if [ ! -f "$page" ]; then bad "$lang: 生成物が無い"; continue; fi
  grep -q "<html lang=\"$lang\">" "$page" && ok "$lang: html lang" || bad "$lang: html lang"
  grep -q 'data-theme="instrument"' "$page" && ok "$lang: data-theme" || bad "$lang: data-theme"
  grep -q 'src="/assets/js/page-journal.js"' "$page" && ok "$lang: page-journal.js" || bad "$lang: page-journal.js"
  missing=0
  for style in "${styles[@]}"; do grep -q "href=\"/assets/css/$style\"" "$page" || { missing=1; echo "  missing link: $style"; }; done
  [ "$missing" -eq 0 ] && ok "$lang: pageStyles の link" || bad "$lang: pageStyles の link"
  # 入口が付ける要素: JOURNAL_SELECTORS の全ての selector が生成物に在る（[data-x] か [data-x='v'] の形）
  missing=0
  while IFS= read -r selector; do
    needle="$(printf '%s' "$selector" | sed -e "s/^\[//" -e "s/\]\$//" -e "s/='/=\"/" -e "s/'\$/\"/")"
    grep -q -- "$needle" "$page" || { missing=1; echo "  missing element: $selector"; }
  done <<< "$selectors"
  [ "$missing" -eq 0 ] && ok "$lang: 部品を付ける要素が全て在る" || bad "$lang: 部品を付ける要素が足りない"
  # 数字は HTML に書かない: まとめの 2 項目は「—」だけ・出所の数字の button は JS が作る
  python3 - "$page" <<'PY' && ok "$lang: 数字の値を HTML に書かない" || bad "$lang: 数字の値を HTML に書いている"
import re, sys
html = open(sys.argv[1], encoding="utf-8").read()
fields = re.findall(r"data-journal-field=['\"][A-Za-z]+['\"][^>]*>([^<]*)<", html)
sys.exit(0 if len(fields) == 2 and all(f.strip() == "—" for f in fields) and "source-value" not in html else 1)
PY
  # インラインの style・script は 0
  if grep -Eq '<style|style=| on[a-z]+=' "$page" || grep -Eo '<script[^>]*>' "$page" | grep -vq 'src='; then bad "$lang: インラインの style／script／イベント"; else ok "$lang: インラインの style／script が 0"; fi
done
grep -q "直近 90 日の記録を、隠さず並べる。" "$out/ja/journal/index.html" && ok "ja: 見出しの文" || bad "ja: 見出しの文"

# 4. 英語のページに日本語の字が 0
if node "$root/tests/site-lang/check-site-lang.mjs" "$out" >/dev/null 2>&1; then ok "英語のページの門（site-lang）"; else bad "英語のページの門"; fi

# 5. CSS の変数の門
if node "$root/scripts/site/check-css-vars.mjs" "$root/site/assets/css/page-journal.css" >/dev/null 2>&1; then ok "page-journal.css の変数"; else bad "page-journal.css の変数"; fi

# 6. 後始末の後に public が汚れていない（site/content の新しい 2 枚は commit する物）
cleanup
if [ -z "$(git -C "$root" status --porcelain -- public)" ]; then ok "public が空"; else bad "public が汚れている"; fi

echo "page-journal: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
