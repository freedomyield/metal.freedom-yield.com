#!/usr/bin/env bash
# tests/site-layout/test-site-layout-nav.sh — nav.njk・footer.njk の生成物（lane W13N の P3）。
# Nunjucks だけで描く（Eleventy の build は走らせない）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "$here/nav-template.test.mjs"
