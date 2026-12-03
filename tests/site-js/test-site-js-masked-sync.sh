#!/usr/bin/env bash
# 伏せる名の一覧の門。
# 1) 今の constants.js で緑
# 2) actor を抜いた写し（試験の dir の下の .tmp-masked-sync/）で赤になる（門が空振りしていない証拠）
# 2 は変異の試しなので、全体を safe-run で包んで流す（憲法 6 章 #23）。
set -euo pipefail
cd "$(dirname "$0")/../.."
TEST_FILE=tests/site-js/masked-fields-sync.test.mjs
WORK_DIR=tests/site-js/.tmp-masked-sync

node --test "$TEST_FILE"

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
trap 'rm -rf "$WORK_DIR"' EXIT
sed 's/"actor", //' site/assets/js/constants.js > "$WORK_DIR/constants.js"
if cmp -s site/assets/js/constants.js "$WORK_DIR/constants.js"; then
  echo "FAIL: the broken copy is identical to constants.js (the sed did not remove actor)" >&2
  exit 1
fi
if MASKED_CONSTANTS_PATH="$PWD/$WORK_DIR/constants.js" node --test "$TEST_FILE" >/dev/null 2>&1; then
  echo "FAIL: the gate stayed green with actor removed from MASKED_FIELD_NAMES" >&2
  exit 1
fi
echo "OK: the gate fails when actor is removed from MASKED_FIELD_NAMES"
