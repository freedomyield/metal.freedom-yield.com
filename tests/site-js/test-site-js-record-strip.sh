#!/usr/bin/env bash
# tests/site-js/test-site-js-record-strip.sh — 記録の帯のデータの形（純関数）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。fixtures/record-strip/ の写しだけを読む。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/record-strip-model.test.mjs"
