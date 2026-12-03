#!/usr/bin/env bash
# check-site-content.mjs の試験（開示の文を書き換えていない門）。実際の public/ を旧と新に渡す確かめも含む。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CHECK="$ROOT/tests/site-content/check-site-content.mjs"
FX="$HERE/fixtures"
PASS=0; FAIL=0

# expect <name> <expected exit 0|1> <args...>
expect() {
  local name="$1" want="$2"; shift 2
  local out code
  out="$(node "$CHECK" "$@" 2>&1)"; code=$?
  if [ "$code" -eq "$want" ]; then PASS=$((PASS+1)); echo "PASS: $name"
  else FAIL=$((FAIL+1)); echo "FAIL: $name (exit $code, want $want)"; echo "$out" | head -5; fi
}

expect "same pages pass"                         0 --old "$FX/old" --new "$FX/new-same" --changed "$FX/changed-text-empty.json"
expect "one sentence changed fails"              1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-empty.json"
expect "changed sentence listed in table passes" 0 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-edited.json"
expect "table entry for another page fails"      1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-wrong-page.json"
expect "table entry whose new is absent fails"   1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-wrong-new.json"
expect "reordered blocks fail"                   1 --old "$FX/old" --new "$FX/new-reordered" --changed "$FX/changed-text-empty.json"
expect "old without main fails"                  1 --old "$FX/old-nomain" --new "$FX/new-same" --changed "$FX/changed-text-empty.json"
expect "new page missing fails"                  1 --old "$FX/old" --new "$FX/new-missing-page" --changed "$FX/changed-text-empty.json"
expect "new page without main fails"             1 --old "$FX/old" --new "$FX/new-nomain" --changed "$FX/changed-text-empty.json"
expect "--pages limits to the named slug"        0 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-empty.json" --pages other
expect "--pages matching no page fails"          1 --old "$FX/old" --new "$FX/new-same" --changed "$FX/changed-text-empty.json" --pages nothing-else
expect "--pages names the slug (both langs)"     1 --old "$FX/old" --new "$FX/new-edited" --changed "$FX/changed-text-empty.json" --pages pledge
expect "shipped changed-text.json is empty list" 0 --old "$ROOT/public" --new "$ROOT/public"

echo "site-content: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
