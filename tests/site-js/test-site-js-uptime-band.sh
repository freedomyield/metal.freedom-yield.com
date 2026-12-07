#!/usr/bin/env bash
# tests/site-js/test-site-js-uptime-band.sh — 累積の稼働の線の描く部品（uptime-band.js）の試験を流す。
# CHAIN: none。ネットワーク・host への接続なし。偽の SVG だけを読む。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/uptime-band.test.mjs"
