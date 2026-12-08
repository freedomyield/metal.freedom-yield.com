#!/usr/bin/env bash
# tests/site-assets/test-glyph-field-gone.sh — canvas の字の粒（glyph-field）が消え、残る物が残っていることを数える（W16G）。
# CHAIN: none。ネットワーク・host・build に触れない。node:test の 1 ファイルずつと grep だけ。
#   P1  site/・tests/・scripts/ に glyph-field・GLYPH_ の参照が 0（この台本の中の文字は除く）。ファイル名にも無い
#   P2  buildUptimeBandPath の参照が 0
#   P3  消さない物（ホームと運用の記録が使う部品・試験）が全て在り、ホームと運用の記録の試験の数が減っていない
#   P5  glyph-field だけが使っていた定数 5 つの参照が 0
#   P4  css-palette.js の鍵は、どれも他の JS が使っている（使う所が 0 の鍵を残さない）
# 試す根は GLYPH_GONE_ROOT（既定は repo の根）。壊しの試しは根を写しに向けて流す。
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
ROOT="${GLYPH_GONE_ROOT:-$REPO}"
. "$REPO/tests/lib/assert.sh"
SELF="$(basename "${BASH_SOURCE[0]}")"
SCAN_DIRS="site tests scripts"

# (P1) 中身の参照
hits=$(cd "$ROOT" && grep -rIlE 'glyph-field|GLYPH_|glyphField|GlyphField' $SCAN_DIRS --exclude="$SELF" 2>/dev/null | tr '\n' ' ')
[ -z "$hits" ] && t_pass "P1 glyph-field・GLYPH_ の参照が 0" || t_fail "P1 glyph-field・GLYPH_ の参照が 0" "$hits"

# (P1) ファイル名
names=$(cd "$ROOT" && find $SCAN_DIRS -iname '*glyph-field*' -not -name "$SELF" 2>/dev/null | tr '\n' ' ')
[ -z "$names" ] && t_pass "P1 glyph-field の名のファイルが 0" || t_fail "P1 glyph-field の名のファイルが 0" "$names"

# (P2) 古い累積の線
hits=$(cd "$ROOT" && grep -rIlw 'buildUptimeBandPath' $SCAN_DIRS --exclude="$SELF" 2>/dev/null | tr '\n' ' ')
[ -z "$hits" ] && t_pass "P2 buildUptimeBandPath の参照が 0" || t_fail "P2 buildUptimeBandPath の参照が 0" "$hits"

# (P3) 消さない物が在る（作る側の部品・累積の線の描き・その試験）
KEEP_FILES="site/assets/js/day-strip.js site/assets/js/cycle-bars.js site/assets/js/uptime-band.js site/assets/js/css-palette.js site/assets/js/svg-element.js site/assets/js/record-strip-model.js site/assets/js/page-home.js site/assets/js/page-journal.js site/assets/css/day-strip.css tests/site-js/uptime-band.test.mjs tests/site-js/css-palette.test.mjs tests/site-js/day-strip-journal.test.mjs"
missing=""
for f in $KEEP_FILES; do [ -f "$ROOT/$f" ] || missing="$missing $f"; done
[ -z "$missing" ] && t_pass "P3 消さない物が全て在る" || t_fail "P3 消さない物が全て在る" "$missing"
grep -q 'export function renderUptimeBand' "$ROOT/site/assets/js/uptime-band.js" 2>/dev/null \
  && grep -q 'export function buildDayStripUptimeBand' "$ROOT/site/assets/js/uptime-band.js" 2>/dev/null \
  && t_pass "P3 uptime-band.js が renderUptimeBand・buildDayStripUptimeBand を出す" \
  || t_fail "P3 uptime-band.js が renderUptimeBand・buildDayStripUptimeBand を出す"

# (P3) ホームと運用の記録の試験の数が減っていない（消す前の数。増えるのは良い・失敗が 0）
EXPECTED_MIN="tests/site-pages/page-home.test.mjs:12 tests/site-pages/page-journal.test.mjs:15 tests/site-js/day-strip-journal.test.mjs:30 tests/site-js/home-model.test.mjs:12 tests/site-js/art-record.test.mjs:35 tests/site-js/uptime-band.test.mjs:1"
# 前提: page-journal の試験は node_modules の nunjucks を読む。無いと 1 件が落ちて数が 14 になる（npm ci が要る）。
NUNJUCKS_DIR="node_modules/nunjucks"
if [ -d "$ROOT/$NUNJUCKS_DIR" ]; then t_pass "P3 前提: $NUNJUCKS_DIR が在る"
else t_fail "P3 前提: $NUNJUCKS_DIR が在る" "無い。npm ci --no-audit --no-fund を先に流す"; EXPECTED_MIN=""; fi
for entry in $EXPECTED_MIN; do
  file="${entry%%:*}"; minimum="${entry##*:}"
  [ -f "$ROOT/$file" ] || { t_fail "P3 $file の試験の数" "ファイルが無い"; continue; }
  out=$(cd "$ROOT" && node --test "$file" 2>&1)
  passed=$(printf '%s\n' "$out" | sed -n 's/^ℹ pass \([0-9]*\)$/\1/p')
  failed=$(printf '%s\n' "$out" | sed -n 's/^ℹ fail \([0-9]*\)$/\1/p')
  if [ "${failed:-x}" = "0" ] && [ "${passed:-0}" -ge "$minimum" ]; then t_pass "P3 $file: pass=$passed (>= $minimum)"
  else t_fail "P3 $file の試験の数" "pass=${passed:-?} fail=${failed:-?} 最小=$minimum"; fi
done

# (P4) css-palette.js が読む鍵を、他の JS が palette.<鍵> で 1 つ以上使う
unused=$(cd "$ROOT" && node --input-type=module -e '
import { readFileSync, readdirSync } from "node:fs";
import { readPalette } from "./site/assets/js/css-palette.js";
const asked = [];
readPalette({}, { getComputedStyleImpl: () => ({ getPropertyValue(name) { asked.push(name); return "x"; } }) });
const dir = "site/assets/js/";
const others = readdirSync(dir).filter((f) => f.endsWith(".js") && f !== "css-palette.js").map((f) => readFileSync(dir + f, "utf8")).join("\n");
const toCamel = (name) => name.slice(2).replace(/-([a-z])/g, (_, c) => c.toUpperCase());
const unused = asked.map(toCamel).filter((key) => !new RegExp("palette\\??\\." + key + "\\b").test(others));
console.log(unused.join(" "));
' 2>&1)
[ -z "$unused" ] && t_pass "P4 css-palette.js の鍵は全て他の JS が使う" || t_fail "P4 css-palette.js の鍵は全て他の JS が使う" "$unused"

# (P5) glyph-field だけが使っていた定数
hits=$(cd "$ROOT" && grep -rIlwE 'PIXEL_RATIO_MAX_WIDE|PIXEL_RATIO_MAX_NARROW|STRIP_ENTRANCE_MS|STRIP_ENTRANCE_COLUMN_DELAY_MS|PEER_SCALE_MAX' $SCAN_DIRS --exclude="$SELF" 2>/dev/null | tr '\n' ' ')
[ -z "$hits" ] && t_pass "P5 使う所が 0 の定数 5 つの参照が 0" || t_fail "P5 使う所が 0 の定数 5 つの参照が 0" "$hits"

t_summary glyph-field-gone
