#!/usr/bin/env bash
# tests/site-photos/test-site-photos-self.sh — 写真の門の自己試験。fixtures（正しい形）は通り、壊した写しは落ちる。
# 重い処理なし（node の検査と前もって作った小さな画像 wrong-width-40.webp）。写しの書き換えは perl（BSD と GNU の sed の差を避ける）。CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
gate="${PHOTO_GATE:-$here/check-site-photos.mjs}"
run="$here/.tmp-self"
pass=0; fail=0
cleanup() { rm -rf "$run"; }
trap cleanup EXIT
fresh() { rm -rf "$run"; mkdir -p "$run"; cp -R "$here/fixtures/." "$run/"; }
photos_js="$run/site/_data/photos.js"
# mutate '<perl の式>': 写しの photos.js を書き換える。書き換えが効かなかった（写しが変わらない）時は、その場で落とす。
mutate() { local before; before="$(cat "$photos_js")"; perl -pi -e "$1" "$photos_js"; [ "$(cat "$photos_js")" != "$before" ] || { echo "FAIL: 書き換えが効かない: $1"; fail=$((fail+1)); }; }
expect_pass() { if node "$gate" "$run" >/dev/null 2>&1; then echo "PASS: $1"; pass=$((pass+1)); else echo "FAIL: $1"; fail=$((fail+1)); fi; }
expect_fail() { if node "$gate" "$run" >/dev/null 2>&1; then echo "FAIL: $1"; fail=$((fail+1)); else echo "PASS: $1"; pass=$((pass+1)); fi; }

fresh; expect_pass "正しい表と置き場は通る"
fresh; rm "$run/site/assets/photos/demo-16.webp"; expect_fail "版のファイルが 1 つ無いと落ちる"
fresh; mutate 's/PHOTO_MAX_BYTES = 300000/PHOTO_MAX_BYTES = 10/'; expect_fail "上限を超えるファイルは落ちる"
fresh; cp "$here/wrong-width-40.webp" "$run/site/assets/photos/demo-32.webp"; expect_fail "版の幅と実物の横が違うと落ちる"
fresh; cp "$run/site/assets/photos/demo-16.webp" "$run/site/assets/photos/stray.webp"; expect_fail "表に無いファイルが置き場に在ると落ちる"
fresh; mutate 's/^const PHOTO_VARIANT_WIDTHS_PX = .*/const PHOTO_VARIANT_WIDTHS_PX = Object.freeze([]);/'; expect_fail "版の幅の定数が空だと落ちる"
fresh; mutate 's/^const PHOTO_VARIANT_WIDTHS_PX.*\n//; s/PHOTO_VARIANT_WIDTHS_PX, PHOTOS/PHOTOS/; s/PHOTO_VARIANT_WIDTHS_PX\.map/[16, 32].map/'; expect_fail "版の幅の定数が無いと落ちる"
fresh; mutate 's/widthPx: 32, heightPx: 24,\s*$/widthPx: 16, heightPx: 12,\n/'; expect_fail "行の widthPx が一番大きい版でないと落ちる"
fresh; mutate 's/Unsplash License", retrievedOn/CC0", retrievedOn/'; expect_fail "許されない許諾は落ちる"
fresh; mutate 's/file: `demo-/file: `other-/'; expect_fail "版のファイル名が名と幅の形でないと落ちる"
fresh; mutate 's/Object\.freeze\(\[16, 32\]\)/Object.freeze([16, 32, 64])/'; expect_fail "表の版が 1 つ増えて実物が無いと落ちる"
fresh; mutate 's/variants: PHOTO_VARIANT_WIDTHS_PX\.map/variants: [16].map/'; expect_fail "行の variants から版が 1 つ消えると落ちる"
echo "test-site-photos-self summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
