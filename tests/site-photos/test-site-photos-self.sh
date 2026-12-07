#!/usr/bin/env bash
# tests/site-photos/test-site-photos-self.sh — 写真の門の自己試験。fixtures（正しい形）は通り、壊した写しは落ちる。
# 重い処理なし（node の検査と magick の小さな画像）。CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
gate="${PHOTO_GATE:-$here/check-site-photos.mjs}"
run="$here/.tmp-self"
pass=0; fail=0
cleanup() { rm -rf "$run"; }
trap cleanup EXIT
fresh() { rm -rf "$run"; mkdir -p "$run"; cp -R "$here/fixtures/." "$run/"; }
photos_js="$run/site/_data/photos.js"
expect_pass() { if node "$gate" "$run" >/dev/null 2>&1; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
expect_fail() { if node "$gate" "$run" >/dev/null 2>&1; then echo "FAIL: $1"; fail=$((fail+1)); else echo "PASS: $1"; pass=$((pass+1)); fi; }

fresh; expect_pass "正しい表と置き場は通る"
fresh; rm "$run/site/assets/photos/demo-16.webp"; expect_fail "版のファイルが 1 つ無いと落ちる"
fresh; sed -i '' 's/PHOTO_MAX_BYTES = 300000/PHOTO_MAX_BYTES = 10/' "$photos_js"; expect_fail "上限を超えるファイルは落ちる"
fresh; magick -size 40x30 gradient:white-blue -strip "$run/site/assets/photos/demo-32.webp"; expect_fail "版の幅と実物の横が違うと落ちる"
fresh; cp "$run/site/assets/photos/demo-16.webp" "$run/site/assets/photos/stray.webp"; expect_fail "表に無いファイルが置き場に在ると落ちる"
fresh; sed -i '' 's/^const PHOTO_VARIANT_WIDTHS_PX = .*/const PHOTO_VARIANT_WIDTHS_PX = Object.freeze([]);/' "$photos_js"; expect_fail "版の幅の定数が空だと落ちる"
fresh; sed -i '' '/^const PHOTO_VARIANT_WIDTHS_PX/d; s/PHOTO_VARIANT_WIDTHS_PX, PHOTOS/PHOTOS/' "$photos_js"; sed -i '' 's/PHOTO_VARIANT_WIDTHS_PX.map/[16, 32].map/' "$photos_js"; expect_fail "版の幅の定数が無いと落ちる"
fresh; sed -i '' 's/widthPx: 32, heightPx: 24,$/widthPx: 16, heightPx: 12,/' "$photos_js"; expect_fail "行の widthPx が一番大きい版でないと落ちる"
fresh; sed -i '' 's/Unsplash License", retrievedOn/CC0", retrievedOn/' "$photos_js"; expect_fail "許されない許諾は落ちる"
fresh; sed -i '' 's/file: `demo-${widthPx}.webp`/file: `other-${widthPx}.webp`/' "$photos_js"; expect_fail "版のファイル名が名と幅の形でないと落ちる"
fresh; sed -i '' 's/PHOTO_VARIANT_WIDTHS_PX = Object.freeze(\[16, 32\])/PHOTO_VARIANT_WIDTHS_PX = Object.freeze([16, 32, 64])/' "$photos_js"; expect_fail "表の版が 1 つ増えて実物が無いと落ちる"
fresh; sed -i '' 's/variants: PHOTO_VARIANT_WIDTHS_PX.map/variants: [16].map/' "$photos_js"; expect_fail "行の variants から版が 1 つ消えると落ちる"
echo "test-site-photos-self summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
