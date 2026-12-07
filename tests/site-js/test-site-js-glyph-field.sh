#!/usr/bin/env bash
# tests/site-js/test-site-js-glyph-field.sh — 記録の帯の描く部品（配置・累積の線・描く部品の煙の試験）を流す。
# CHAIN: none。ネットワーク・host への接続なし。fixtures/record-strip/ の写しだけを読む。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/glyph-field.test.mjs"
