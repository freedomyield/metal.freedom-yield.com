#!/usr/bin/env bash
# tests/site-js/test-site-js-draw-on-view.sh — draw-on-view.test.mjs を走らせる（lane W13H）。
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/draw-on-view.test.mjs
