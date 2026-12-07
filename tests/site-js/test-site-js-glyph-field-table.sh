#!/usr/bin/env bash
# tests/site-js/test-site-js-glyph-field-table.sh — 記録の帯の「表で見る」（glyph-field-table.js）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。fixtures/record-strip/ の写しだけを読む。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/glyph-field-table.test.mjs"
