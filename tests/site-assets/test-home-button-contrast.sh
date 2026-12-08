#!/usr/bin/env bash
# tests/site-assets/test-home-button-contrast.sh — トップ（en・ja）の「Delegate」ボタン a.home-button の文字の色が背景と同じにならないことを守る（2026-12-08）。
# 理由: テーマの素のリンクの規則 [data-theme="instrument"] a (0,1,1) が .home-button (0,1,0) の color に勝ち、文字が背景と同じ青になった。
# CHAIN: none。build・ネットワークに触れない。grep と sed だけ（ブラウザは使わない。計算された色は経営者の目視と playwright の比べで確かめた）。
#   P1  組み上がったトップ（en・ja）の head で、page-home の css が theme-instrument の css より後に読まれる
#   P2  トップ（en・ja）に a の class="home-button" が在る
#   P3  page-home.css の .home-button の規則（color を決める物）のセレクタは a.home-button で、素の .home-button { ではない
#   P4  その color と background のトークンの値が違う（tokens.css）
# 試す根は HOME_BUTTON_ROOT（既定は repo の根）。壊しの試しは根を写しに向けて流す。
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
ROOT="${HOME_BUTTON_ROOT:-$REPO}"
. "$REPO/tests/lib/assert.sh"
CSS="$ROOT/site/assets/css/page-home.css"
TOKENS="$ROOT/site/assets/css/tokens.css"

for page in public/index.html public/ja/index.html; do
  f="$ROOT/$page"
  theme=$(grep -n 'assets/css/theme-instrument\.' "$f" | head -1 | cut -d: -f1)
  home=$(grep -n 'assets/css/page-home\.' "$f" | head -1 | cut -d: -f1)
  if [ -n "$theme" ] && [ -n "$home" ] && [ "$home" -gt "$theme" ]; then
    t_pass "P1 $page: page-home の css が theme-instrument の後"
  else
    t_fail "P1 $page: page-home の css が theme-instrument の後" "theme=$theme home=$home"
  fi
  n=$(grep -c '<a class="home-button"' "$f")
  [ "$n" -ge 1 ] && t_pass "P2 $page: a.home-button が在る($n)" || t_fail "P2 $page: a.home-button が在る" "got=$n"
done

# color を決める .home-button の規則のブロックを取り出す（行頭の selector { から次の } まで）
block=$(awk '/^(a)?\.home-button \{/{p=1} p{print} p&&/\}/{exit}' "$CSS")
sel=$(printf '%s' "$block" | head -1)
case "$sel" in
  "a.home-button {") t_pass "P3 .home-button の規則のセレクタは a.home-button" ;;
  *) t_fail "P3 .home-button の規則のセレクタは a.home-button" "got=[$sel]" ;;
esac
colorToken=$(printf '%s' "$block" | sed -n 's/^[[:space:]]*color: var(\(--[a-z-]*\)).*/\1/p')
bgToken=$(printf '%s' "$block" | sed -n 's/^[[:space:]]*background: var(\(--[a-z-]*\)).*/\1/p')
cv=$(sed -n "s/^[[:space:]]*$colorToken: \([^;]*\);.*/\1/p" "$TOKENS" | head -1)
bv=$(sed -n "s/^[[:space:]]*$bgToken: \([^;]*\);.*/\1/p" "$TOKENS" | head -1)
if [ -n "$colorToken" ] && [ -n "$bgToken" ] && [ -n "$cv" ] && [ -n "$bv" ] && [ "$cv" != "$bv" ]; then
  t_pass "P4 文字($colorToken=$cv)と背景($bgToken=$bv)の値が違う"
else
  t_fail "P4 文字と背景の値が違う" "color=$colorToken:$cv bg=$bgToken:$bv"
fi
t_summary home-button-contrast
