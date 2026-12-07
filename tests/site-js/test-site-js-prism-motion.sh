#!/usr/bin/env bash
# tests/site-js/test-site-js-prism-motion.sh — prism-motion.js の試験を走らせる。
# CHAIN: none（ネットワークに出ない。Node 内蔵の node:test だけ）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/prism-motion.test.mjs"
