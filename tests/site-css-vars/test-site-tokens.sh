#!/usr/bin/env bash
# 新しいトークン（設計書 6.2・6.3・6.9）の試験。node:test。CHAIN: none（ネットワークに出ない）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/site-tokens.test.mjs"
