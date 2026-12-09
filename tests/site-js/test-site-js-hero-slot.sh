#!/usr/bin/env bash
# tests/site-js/test-site-js-hero-slot.sh — hero-slot.test.mjs を走らせる
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/hero-slot.test.mjs
