#!/usr/bin/env bash
# tests/site-assets/test-retired-assets.sh — 役を終えた旧の部品のファイル（設計書 7.7 の「消す」）の門。
#   P1 消した物が git の追う物に 0 件
#   P2 site/・scripts/・eleventy.config.mjs に、消した物の道の参照が 0 件
#   P3 消さない物（設計書 5.3 の URL の置き場）が全て在り、git が追っている
# 重い処理なし（git と grep だけ）。CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
# 照らす repo の根は RETIRED_ASSETS_ROOT で替えられる（壊しの試しの写しに向けるため）。
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="${RETIRED_ASSETS_ROOT:-$(cd "$here/../.." && pwd)}"

# 消した物（repo の道。dir は末尾 /）。消すたびに足す。
RETIRED_PATHS=(
  "public/assets/hero-3d-bg.svg"
  "public/assets/network-map.svg"
  "public/styles.css"
  "public/assets/main.js"
  "public/assets/hero-3d/"
  "public/assets/bg-3d.js"
  "public/assets/vendor/three.module.min.js"
  "public/assets/vendor/leaflet/leaflet.js"
  "public/assets/vendor/leaflet/leaflet.css"
  "public/assets/fonts/"
  "public/assets/hero-images/"
  "public/assets/peer-map.js"
  "public/assets/incidents.js"
  "public/assets/journal.js"
  "public/assets/network.js"
  "public/assets/photos/circuit-board-480.webp"
  "public/assets/photos/circuit-board-960.webp"
  "public/assets/photos/circuit-board.jpg"
  "public/assets/photos/circuit-board.webp"
  "public/assets/photos/dark-code-480.webp"
  "public/assets/photos/dark-code-960.webp"
  "public/assets/photos/dark-code.jpg"
  "public/assets/photos/dark-code.webp"
  "public/assets/photos/data-center-480.webp"
  "public/assets/photos/data-center-960.webp"
  "public/assets/photos/data-center.jpg"
  "public/assets/photos/data-center.webp"
  "public/assets/photos/datacenter-aisle-480.webp"
  "public/assets/photos/datacenter-aisle-960.webp"
  "public/assets/photos/datacenter-aisle.jpg"
  "public/assets/photos/datacenter-aisle.webp"
  "public/assets/photos/focused-work-480.webp"
  "public/assets/photos/focused-work-960.webp"
  "public/assets/photos/focused-work.jpg"
  "public/assets/photos/focused-work.webp"
  "public/assets/photos/metropolis-480.webp"
  "public/assets/photos/metropolis-960.webp"
  "public/assets/photos/metropolis.jpg"
  "public/assets/photos/metropolis.webp"
  "public/assets/photos/team-meeting-480.webp"
  "public/assets/photos/team-meeting-960.webp"
  "public/assets/photos/team-meeting.jpg"
  "public/assets/photos/team-meeting.webp"
  "public/assets/photos/team-working-480.webp"
  "public/assets/photos/team-working-960.webp"
  "public/assets/photos/team-working.jpg"
  "public/assets/photos/team-working.webp"
)
# 消した物の参照を数える所（ここが新しいサイトの素と build の台本）
REFERENCE_SCOPES=("site" "scripts" "eleventy.config.mjs" "caddy")
# 消さない物のファイル（設計書 5.3・7.7 の一覧の外）
KEPT_FILES=(
  "public/assets/og.png"
  "public/manifest.json"
  "public/sw.js"
  "public/assets/apple-touch-icon.png"
  "public/assets/gtag-init.js"
  "public/index.html"
  "public/ja/index.html"
  "public/404.html"
  "public/ja/404.html"
)
# 消さない物の dir（中に git の追う物が 1 つ以上）
KEPT_DIRS=("public/api/" "public/.well-known/")

pass=0; fail=0
ok() { echo "PASS: $1"; pass=$((pass+1)); }
ng() { echo "FAIL: $1"; fail=$((fail+1)); }

count_tracked() { git -C "$root" ls-files -- "$1" | wc -l | tr -d ' '; }

# 道の public/ の後ろ（例 assets/hero-3d-bg.svg）。URL でも相対の道でも当たる
reference_token() { printf '%s' "${1#public/}"; }

count_references() {
  local token="$1" scope total=0 n
  for scope in "${REFERENCE_SCOPES[@]}"; do
    [ -e "$root/$scope" ] || continue
    n="$(grep -rF -- "$token" "$root/$scope" 2>/dev/null | wc -l | tr -d ' ')"
    total=$((total + n))
  done
  printf '%s' "$total"
}

check_retired() {
  local path="$1" tracked refs
  tracked="$(count_tracked "$path")"
  if [ "$tracked" -eq 0 ]; then ok "P1 git が追わない: $path"; else ng "P1 git がまだ追う: $path ($tracked)"; fi
  refs="$(count_references "$(reference_token "$path")")"
  if [ "$refs" -eq 0 ]; then ok "P2 参照 0: $path"; else ng "P2 参照が残る: $path ($refs)"; fi
}

check_kept_file() {
  local path="$1"
  if [ -f "$root/$path" ] && [ "$(count_tracked "$path")" -eq 1 ]; then ok "P3 在る: $path"; else ng "P3 無い: $path"; fi
}

check_kept_dir() {
  local path="$1"
  if [ "$(count_tracked "$path")" -ge 1 ]; then ok "P3 在る: $path"; else ng "P3 無い: $path"; fi
}

if ! git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
  echo "FAIL: git の repo でない（安全な側に倒して落とす）"; exit 1
fi
for p in "${RETIRED_PATHS[@]}"; do check_retired "$p"; done
for p in "${KEPT_FILES[@]}"; do check_kept_file "$p"; done
for p in "${KEPT_DIRS[@]}"; do check_kept_dir "$p"; done

echo "test-retired-assets summary: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
