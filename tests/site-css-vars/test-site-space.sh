#!/usr/bin/env bash
# 余白の段（--space-N）の試験。node:test。CHAIN: none（ネットワークに出ない）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/site-space.test.mjs"
