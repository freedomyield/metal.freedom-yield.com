#!/usr/bin/env bash
# journal-view（cycle の鎖と日誌の DOM）の試験を node:test で走らせる。
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/journal-view.test.mjs
