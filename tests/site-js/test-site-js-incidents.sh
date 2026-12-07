#!/usr/bin/env bash
# incidents-model / incidents-view の試験を node:test で走らせる。
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/incidents.test.mjs
