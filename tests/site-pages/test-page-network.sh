#!/usr/bin/env bash
# tests/site-pages/test-page-network.sh — ネットワークのページ（lane W10N）。
# site/content の network.njk（en・ja）を .tmp-network-out へ build し、生成物を照らし、入口の JS の試験を流し、消す。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$here/.tmp-network-out"
pass=0; fail=0
ok()  { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }
cleanup() { rm -rf "$out" "$here/.tmp-build.log"; }
trap cleanup EXIT
cleanup

before="$(git -C "$root" status --porcelain -- public site/content)"

# 1. 入口の JS（偽の DOM と偽の fetchFeed）
if node --test "$here/page-network.test.mjs" >/dev/null 2>&1; then ok "入口の JS の試験"; else bad "入口の JS の試験"; fi

# 2. build（重い処理。呼ぶ側が loadavg と時刻を見る）
if (cd "$root" && npx @11ty/eleventy --config=eleventy.config.mjs --output="tests/site-pages/.tmp-network-out" >"$here/.tmp-build.log" 2>&1); then ok "build が通る"; else bad "build が通らない"; tail -5 "$here/.tmp-build.log"; fi

# 3. 生成物の検査（言語ごと）
check_page() {
  local lang="$1" file="$2" theme_attr='data-theme="instrument"'
  local label="$lang"
  [ -f "$file" ] || { bad "$label: 生成物が無い"; return; }
  grep -q "<html lang=\"$lang\">" "$file" && ok "$label: html lang" || bad "$label: html lang"
  grep -q "$theme_attr" "$file" && ok "$label: data-theme が instrument" || bad "$label: data-theme"
  grep -q '<script type="module" src="/assets/js/page-network.js"></script>' "$file" && ok "$label: page-network.js" || bad "$label: page-network.js"
  grep -q '<link rel="stylesheet" href="/assets/css/page-network.css">' "$file" && ok "$label: page-network.css の link" || bad "$label: page-network.css の link"
  grep -q 'id="peer-map"' "$file" && grep -q 'data-peer-map-status' "$file" && grep -q 'data-network-status' "$file" && ok "$label: 部品を付ける要素" || bad "$label: 部品を付ける要素"
  grep -q 'href="/assets/vendor/maplibre/maplibre-gl.css"' "$file" && grep -q 'src="/assets/vendor/pmtiles/pmtiles.js"' "$file" && grep -q 'src="/assets/vendor/basemaps/basemaps.js"' "$file" && ok "$label: 地図の vendor の写し（maplibre の css・pmtiles・basemaps）を読む" || bad "$label: 地図の vendor の読み込み"
  grep -qi 'leaflet' "$file" && bad "$label: Leaflet の語が残っている" || ok "$label: Leaflet の語が無い"
  # 入口と部品が書く data-field が全て在る
  local missing=0 f
  for f in totalValidators generatedAt fee_2 fee_2_5 fee_5_10 fee_10p stake_2_10k stake_10_100k stake_100k_1m stake_1m_plus self_nodeId self_fee self_stake self_feeBucket self_stakeBucket feed_gini feed_fee_market feed_changes; do
    grep -q "data-field=\"$f\"" "$file" || { echo "  無い: data-field=$f"; missing=1; }
  done
  [ "$missing" -eq 0 ] && ok "$label: data-field が全て在る" || bad "$label: data-field が足りない"
  # 数字は HTML に書かない: data-field の中身は全て「—」
  if python3 -I - "$file" <<'PY'
import re, sys
html = open(sys.argv[1], encoding="utf8").read()
bad = [m.group(1) for m in re.finditer(r'data-field="(?!feed_)[^"]*"[^>]*>([^<]*)<', html) if m.group(1).strip() != "—"]
print("  中身が「—」でない data-field:", len(bad)) if bad else None
sys.exit(1 if bad else 0)
PY
  then ok "$label: data-field の中身は全て —"; else bad "$label: data-field に数字などがある"; fi
  # インラインの style・script が無い（src の有る script は可）
  if grep -qE '<[^>]*[[:space:]]style=|<style[[:space:]>]' "$file"; then bad "$label: インラインの style"; else ok "$label: インラインの style 0"; fi
  if grep -qE '<script([[:space:]][^>]*)?>' "$file" && grep -E '<script([[:space:]][^>]*)?>' "$file" | grep -qv 'src='; then bad "$label: インラインの script"; else ok "$label: インラインの script 0"; fi
}
check_page en "$out/network/index.html"
check_page ja "$out/ja/network/index.html"

# 4. 英語のページに日本語が 0（門 site-lang）
if node "$root/tests/site-lang/check-site-lang.mjs" "$out" >/dev/null 2>&1; then ok "英語のページに日本語が 0（site-lang）"; else bad "英語のページに日本語の字がある"; fi

# 5. 後始末の後に public と site/content が増減していない
cleanup
after="$(git -C "$root" status --porcelain -- public site/content)"
if [ "$before" = "$after" ]; then ok "public と site/content が汚れていない"; else bad "public か site/content が変わった"; fi

echo "page-network: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
