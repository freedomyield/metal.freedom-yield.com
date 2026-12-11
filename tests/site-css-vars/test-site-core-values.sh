#!/usr/bin/env bash
# コアの値（font-family・font-weight・色）の直書きが無いことの試験。node:test。CHAIN: none（ネットワークに出ない）。
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node --test "${here}/site-core-values.test.mjs"
