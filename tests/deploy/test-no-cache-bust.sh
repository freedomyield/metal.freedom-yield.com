#!/usr/bin/env bash
# Regression test: the cache-bust step is gone from deploy.yml (the site
# build names assets by content hash, so ?v=<sha> stamping has no target).
#   P1 deploy.yml has no cache-bust / old-asset strings
#   P2 deploy.yml step names = the original list minus the one cache-bust step
#   P3 validate.yml and ci-main.yml both keep job site-build and its test line
# Env: DEPLOY_YML / VALIDATE_YML / CI_MAIN_YML point at other files (mutation tests);
#      BASE_COMMIT is the commit holding the original deploy.yml.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEPLOY_YML="${DEPLOY_YML:-$ROOT/.github/workflows/deploy.yml}"
VALIDATE_YML="${VALIDATE_YML:-$ROOT/.github/workflows/validate.yml}"
CI_MAIN_YML="${CI_MAIN_YML:-$ROOT/.github/workflows/ci-main.yml}"
BASE_COMMIT="${BASE_COMMIT:-a92f9eb}"
CACHE_BUST_STEP="Cache-bust assets URL with current commit hash"
SITE_BUILD_TEST="tests/site-build/test-site-build.sh"
FAIL=0
fail() { echo "FAIL: $1"; FAIL=1; }

for s in '?v=' 'Cache-bust' 'main.js' 'hero-3d' 'bg-3d' 'styles.css'; do
  n=$(grep -c -F -- "$s" "$DEPLOY_YML")
  [ "$n" -eq 0 ] || fail "P1 deploy.yml has $n line(s) with '$s'"
done

stepNames() { grep -E '^      - name:' | sed -E 's/^      - name: //'; }
expected=$(git -C "$ROOT" show "$BASE_COMMIT:.github/workflows/deploy.yml" | stepNames | grep -v -x -F -- "$CACHE_BUST_STEP")
actual=$(stepNames < "$DEPLOY_YML")
[ "$expected" = "$actual" ] || fail "P2 step names differ from the original minus the cache-bust step"

for f in "$VALIDATE_YML" "$CI_MAIN_YML"; do
  grep -qE '^  site-build:' "$f" || fail "P3 $(basename "$f") has no job site-build"
  grep -q -F -- "bash $SITE_BUILD_TEST" "$f" || fail "P3 $(basename "$f") has no $SITE_BUILD_TEST line"
done

[ "$FAIL" -eq 0 ] && echo "PASS: no-cache-bust (P1-P3)"
exit "$FAIL"
