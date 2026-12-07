#!/usr/bin/env bash
# tests/site-js/test-site-js-home-model.sh — home-model.test.mjs を走らせる（lane W13H）。
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/home-model.test.mjs
