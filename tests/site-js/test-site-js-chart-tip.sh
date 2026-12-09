#!/usr/bin/env bash
# tests/site-js/test-site-js-chart-tip.sh — chart-tip.test.mjs を走らせる
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/chart-tip.test.mjs
