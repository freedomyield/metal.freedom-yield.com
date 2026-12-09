#!/usr/bin/env bash
# tests/site-js/test-site-js-hero-glow.sh — hero-glow.test.mjs を走らせる
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/hero-glow.test.mjs
