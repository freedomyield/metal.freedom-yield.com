#!/usr/bin/env bash
# tests/site-js/test-site-js-prism-model.sh — prism-model.js の試験を走らせる。
# CHAIN: none（ネットワークに出ない。Node 内蔵の node:test だけ）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/prism-model.test.mjs"
