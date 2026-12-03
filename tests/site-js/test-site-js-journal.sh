#!/usr/bin/env bash
# journal-model の試験を node:test で走らせる。
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/journal-model.test.mjs
