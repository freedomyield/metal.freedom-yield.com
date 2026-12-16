#!/usr/bin/env bash
# Regression test: the cache-bust step is gone from deploy.yml (the site
# build names assets by content hash, so ?v=<sha> stamping has no target).
#   P1 deploy.yml has no cache-bust / old-asset strings
#   P2 deploy.yml step names = the original list minus the one cache-bust step
#   P3 the site build stays in the pre-push suite: scripts/commit-check/checks.list
#      has a tests/run-all-tests.sh line with no --exclude / --pattern, and
#      tests/site-build/test-site-build.sh exists and is executable (run-all-tests
#      discovers it, so the pre-push check runs it)
# Env: DEPLOY_YML / CHECKS_LIST / SITE_BUILD_TEST_FILE point at other files (mutation tests);
#      BASE_DEPLOY_YML is the fixed copy of the original deploy.yml (commit a92f9eb).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEPLOY_YML="${DEPLOY_YML:-$ROOT/.github/workflows/deploy.yml}"
CHECKS_LIST="${CHECKS_LIST:-$ROOT/scripts/commit-check/checks.list}"
BASE_DEPLOY_YML="${BASE_DEPLOY_YML:-$ROOT/tests/deploy/fixtures/deploy-a92f9eb.yml}"
CACHE_BUST_STEP="Cache-bust assets URL with current commit hash"
SITE_BUILD_TEST="tests/site-build/test-site-build.sh"
SITE_BUILD_TEST_FILE="${SITE_BUILD_TEST_FILE:-$ROOT/$SITE_BUILD_TEST}"
FAIL=0
fail() { echo "FAIL: $1"; FAIL=1; }

for s in '?v=' 'Cache-bust' 'main.js' 'hero-3d' 'bg-3d' 'styles.css'; do
  n=$(grep -c -F -- "$s" "$DEPLOY_YML")
  [ "$n" -eq 0 ] || fail "P1 deploy.yml has $n line(s) with '$s'"
done

stepNames() { grep -E '^      - name:' | sed -E 's/^      - name: //'; }
[ -s "$BASE_DEPLOY_YML" ] || fail "P2 cannot read $BASE_DEPLOY_YML"
expected=$(stepNames < "$BASE_DEPLOY_YML" | grep -v -x -F -- "$CACHE_BUST_STEP")
actual=$(stepNames < "$DEPLOY_YML")
[ "$expected" = "$actual" ] || fail "P2 step names differ from the original minus the cache-bust step"

# P3: checks.list must run the whole suite (a run-all-tests line without a filter flag).
if [ ! -s "$CHECKS_LIST" ]; then
  fail "P3 cannot read $CHECKS_LIST"
else
  runall=$(grep -F -- 'tests/run-all-tests.sh' "$CHECKS_LIST" | grep -v -E -- '--exclude|--pattern')
  [ -n "$runall" ] || fail "P3 checks.list has no tests/run-all-tests.sh line without --exclude / --pattern"
fi
[ -f "$SITE_BUILD_TEST_FILE" ] || fail "P3 $SITE_BUILD_TEST is missing"
[ -x "$SITE_BUILD_TEST_FILE" ] || fail "P3 $SITE_BUILD_TEST is not executable"

[ "$FAIL" -eq 0 ] && echo "PASS: no-cache-bust (P1-P3)"
exit "$FAIL"
