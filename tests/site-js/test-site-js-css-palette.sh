#!/usr/bin/env bash
# css-palette.js と feed-urls.js の incidents の試験（node:test）。
# CHAIN: none（ネットワークに出ない）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/css-palette.test.mjs"
