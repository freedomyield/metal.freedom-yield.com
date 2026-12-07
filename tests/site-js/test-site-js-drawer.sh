#!/usr/bin/env bash
# 出所の引き出しのデータの形の試験と、伏せる名の洗い出しを今の public/api に走らせる確かめ
set -euo pipefail
cd "$(dirname "$0")/../.."

readonly MODEL_TEST="tests/site-js/source-drawer-model.test.mjs"
readonly MASKED_FIELDS_SCRIPT="scripts/site/list-masked-fields.mjs"
readonly REQUIRED_MASKED_NAME="signing_actor"

node --test "$MODEL_TEST"

listed="$(node "$MASKED_FIELDS_SCRIPT")"
printf '%s\n' "$listed" | node -e '
  const names = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
  const required = process.argv[1];
  const sortedUnique = [...new Set(names)].sort();
  if (!Array.isArray(names) || JSON.stringify(names) !== JSON.stringify(sortedUnique)) { console.error("FAIL: list is not a sorted unique array"); process.exit(1); }
  if (!names.includes(required)) { console.error("FAIL: " + required + " is not in the list"); process.exit(1); }
  console.log("PASS: masked field list = " + JSON.stringify(names));
' "$REQUIRED_MASKED_NAME"
