#!/usr/bin/env bash
# tests/site-build/test-site-build.sh
#
# Build-match gate: after `npm ci && npm run build`, public/ must not differ
# from what is committed (no hand-edited generated HTML, no source change
# without a rebuild). Includes public/api/ and every other file under public/.
#
# break-to-prove: in a throw-away git worktree under tests/site-build/.tmp-wt,
# public/index.html gets one extra character (and, separately, a new stray
# file appears). The same judgement must say "dirty" for both. A case that
# expects FAIL and gets FAIL counts as PASS.
#
# Module scope: ESM is declared for site/ only (site/package.json). The root
# package.json must not set "type", or the root CommonJS files (scripts/lib/*.js,
# public/status/status-calc.js) stop loading. Node's syntax detection would let
# site/ work without the declaration, so the declaration is checked directly.
#
# CHAIN: none — no broadcast. Touches only this repo's working tree.

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO" || exit 1

TMP_WT="tests/site-build/.tmp-wt"
pass=0
fail=0

ok()  { pass=$((pass + 1)); echo "PASS: $1"; }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; }

cleanup() {
  git worktree remove --force "$TMP_WT" >/dev/null 2>&1 || true
  rm -rf "$TMP_WT"
  git worktree prune >/dev/null 2>&1 || true
}
trap cleanup EXIT

# The one judgement used by every case: prints the porcelain lines under
# public/ of the working tree at $1. Empty output = clean (safe side: any
# line, including an unreadable status, counts as dirty).
public_changes() {
  git -C "$1" status --porcelain -- public
}

# Case 0: module scope. Safe side: a missing/unreadable file or any other value
# fails (only site/ = "module" and root = no "type" passes).
module_type() {
  node -e 'try { process.stdout.write(String(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).type)); } catch { process.stdout.write("unreadable"); }' "$1"
}
if [ "$(module_type site/package.json)" = "module" ] \
  && [ "$(module_type package.json)" = "undefined" ]; then
  ok "ESM is scoped to site/ (site/package.json type=module, root has no type)"
else
  bad "module scope wrong: site/package.json must be type=module and the root package.json must have no type"
fi

# Case 1: real build leaves public/ byte-for-byte as committed.
if npm ci --prefer-offline --no-audit --no-fund >/dev/null 2>&1 \
  && npm run build >/dev/null 2>&1; then
  changes="$(public_changes "$REPO")"
  if [ -z "$changes" ]; then
    ok "build leaves public/ unchanged"
  else
    bad "build changed public/:"
    printf '  %s\n' "$changes"
  fi
else
  bad "npm ci / npm run build did not succeed"
fi

# Case 2 and 3 (break-to-prove): the same judgement must catch a 1-char edit
# of a generated file and a stray new file.
cleanup
if git worktree add --detach "$TMP_WT" HEAD >/dev/null 2>&1; then
  printf 'x' >> "$TMP_WT/public/index.html"
  if [ -n "$(public_changes "$TMP_WT")" ]; then
    ok "judgement fails when public/index.html gets one extra character (expected FAIL, got FAIL)"
  else
    bad "judgement missed a 1-char edit of public/index.html"
  fi
  git -C "$TMP_WT" checkout -- public/index.html
  printf 'stray' > "$TMP_WT/public/.site-build-stray"
  if [ -n "$(public_changes "$TMP_WT")" ]; then
    ok "judgement fails when a stray file appears under public/ (expected FAIL, got FAIL)"
  else
    bad "judgement missed a stray file under public/"
  fi
else
  bad "could not create the throw-away worktree"
fi

echo "site-build: $pass PASS / $fail FAIL"
[ "$fail" -eq 0 ]
