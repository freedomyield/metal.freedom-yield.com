#!/usr/bin/env bash
# tests/notify-route-gates/test-notify-hygiene.sh — mechanical gates for the parts of the notify single route.
# Gates: (1) no AI-call stage  (2) no token-shaped literal  (3) path strings only on definition lines.
# Moved from the old relay bundle's hygiene test (git show 2b13dfd:tests/notify-relay/test-notify-relay-hygiene.sh); the old "diff is new
# files only" gate is not moved: this bundle rebuilds files that exist.
# Parts checked (one definition point, ROUTE_PARTS): the 5 libs, the flush, the report and the installer of the route.
# Safe side: a part that is missing or unreadable is a FAIL; a pattern list whose fingerprint differs is a FAIL.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Read-only on the repo; the mutated copies are made in a temp dir.
# Usage: bash tests/notify-route-gates/test-notify-hygiene.sh   (GATE_REPO_ROOT=<copy of the repo> checks a plain copy: the mutation net)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="${GATE_REPO_ROOT:-$(cd "$HERE/../.." && pwd -P)}"
# shellcheck source=tests/lib/assert.sh
. "$HERE/../lib/assert.sh"
. "$HERE/../lib/tmpdir-guard.sh"

PATTERNS_REL="tests/notify-route-gates/fixtures/no-ai.patterns.json"
PATTERNS_PATH="${HYGIENE_PATTERNS_OVERRIDE:-$REPO_ROOT/$PATTERNS_REL}"
# the pattern list is a shared copy: its fingerprint is pinned
PATTERNS_SHA256="8c03079e6752b816149b467257dd527c34aa0022a235eaf6e385846937a3c53f"
ROUTE_PARTS="scripts/lib/notify-config.sh scripts/lib/notify-text.sh scripts/lib/notify-put.sh scripts/lib/notify-spool.sh scripts/lib/notify-send.sh scripts/notify-flush.sh scripts/notify-report.sh scripts/install-notify-route.sh"
# where a token-shaped literal must not stand either: the tests of the route (the pattern list itself is exempt)
TOKEN_TEST_DIRS="tests/notify-lib tests/notify-send tests/install-notify-route tests/notify-route-gates"
TOKEN_TEST_FILES="tests/lib/notify-fakes.sh"
TOKEN_EXEMPT_REL="$PATTERNS_REL"
TOKEN_RE='[A-Za-z0-9_-]{43}'
PATH_RE="['\"](/|\./|\.\./)[A-Za-z]"
MUTATION_TARGET_REL="scripts/lib/notify-put.sh"

TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
TMP_ROOT="$(tg_make_tmpdir notify-hygiene "$TMP_BASE")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$TMP_ROOT"' EXIT

# a gate that cannot run fails, in CI or not (safe side: no SKIP that ends 0)
if ! command -v jq >/dev/null 2>&1; then echo "FAIL: jq not available (the gate cannot run)"; exit 1; fi

escape_ere() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|/-]/\\&/g'; }

# stdin matches (ASCII case-insensitive substring; boundary "word" needs non-word neighbours)
text_hits_stdin() {
  local text=$1 boundary=$2 esc
  esc="$(escape_ere "$text")"
  if [ "$boundary" = "word" ]; then
    LC_ALL=C grep -qiE "(^|[^A-Za-z0-9_])${esc}([^A-Za-z0-9_]|\$)"
  else
    LC_ALL=C grep -qiE -- "$esc"
  fi
}

# prints "id" for each pattern that hits file $1
scan_file_for_ai() {
  local file=$1 id text boundary
  while IFS=$'\t' read -r id text boundary; do
    if text_hits_stdin "$text" "$boundary" < "$file"; then echo "$id"; fi
  done < <(jq -r '.patterns[] | [.id, .text, .boundary] | @tsv' "$PATTERNS_PATH")
}

# prints the file name when it holds a token-shaped run
token_hit() {
  LC_ALL=C grep -qE "(^|[^A-Za-z0-9_-])${TOKEN_RE}([^A-Za-z0-9_-]|\$)" "$1" && echo "$1"
  return 0
}

# prints the count of lines with a path string that are not definition lines (^NAME=)
path_bad_count() {
  LC_ALL=C grep -nE "$PATH_RE" "$1" | grep -cvE '^[0-9]+:[A-Z_]+=' || true
}

# ---- 1. the pattern list: fingerprint and the matcher itself --------------------------------------------------
if [ ! -r "$PATTERNS_PATH" ]; then t_fail "the AI pattern list is readable" "$PATTERNS_REL"; t_summary notify-hygiene; exit 1; fi
actual_sha="$(shasum -a 256 "$PATTERNS_PATH" | cut -d' ' -f1)"
t_assert_eq "patterns fixture sha256 matches the shared copy" "$PATTERNS_SHA256" "$actual_sha"

bad=0
while IFS=$'\t' read -r id text boundary hit miss; do
  printf '%s\n' "$hit" | text_hits_stdin "$text" "$boundary" || { echo "  hit not matched: $id"; bad=$((bad + 1)); }
  if printf '%s\n' "$miss" | text_hits_stdin "$text" "$boundary"; then echo "  miss matched: $id"; bad=$((bad + 1)); fi
done < <(jq -r '.patterns[] | [.id, .text, .boundary, .hit, .miss] | @tsv' "$PATTERNS_PATH")
n_pat="$(jq '.patterns | length' "$PATTERNS_PATH")"
t_assert_eq "matcher agrees with every pattern's hit/miss ($n_pat patterns)" "0" "$bad"
if [ "${n_pat:-0}" -gt 0 ] 2>/dev/null; then t_pass "the pattern list is not empty"; else t_fail "the pattern list is not empty" "n=$n_pat"; fi

# ---- 2. every part exists and holds no AI-call stage ----------------------------------------------------------
missing=0; ai_hits=""
for rel in $ROUTE_PARTS; do
  if [ ! -f "$REPO_ROOT/$rel" ]; then echo "  missing: $rel"; missing=$((missing + 1)); continue; fi
  h="$(scan_file_for_ai "$REPO_ROOT/$rel" | tr '\n' ' ')"
  if [ -n "$h" ]; then ai_hits="$ai_hits $rel:[$h]"; fi
done
t_assert_eq "all parts of the route exist" "0" "$missing"
t_assert_eq "no AI-call pattern in the parts" "" "${ai_hits# }"

# ---- 3. no token-shaped literal in the parts or in the tests of the route (the pattern list exempt) -----------
tok_files=""
for rel in $ROUTE_PARTS $TOKEN_TEST_FILES; do
  [ -f "$REPO_ROOT/$rel" ] || continue
  h="$(token_hit "$REPO_ROOT/$rel")"
  if [ -n "$h" ]; then tok_files="$tok_files $rel"; fi
done
for d in $TOKEN_TEST_DIRS; do
  [ -d "$REPO_ROOT/$d" ] || { t_fail "test dir exists: $d"; continue; }
  while IFS= read -r f; do
    [ "$f" = "$REPO_ROOT/$TOKEN_EXEMPT_REL" ] && continue
    h="$(token_hit "$f")"
    if [ -n "$h" ]; then tok_files="$tok_files ${f#"$REPO_ROOT"/}"; fi
  done < <(find "$REPO_ROOT/$d" -type f)
done
t_assert_eq "no token-shaped (43 characters) literal in the parts and the route tests" "" "${tok_files# }"

# ---- 4. path strings only on definition lines (^NAME=) --------------------------------------------------------
path_bad=""
for rel in $ROUTE_PARTS; do
  [ -f "$REPO_ROOT/$rel" ] || continue
  n="$(path_bad_count "$REPO_ROOT/$rel")"
  if [ "$n" != "0" ]; then path_bad="$path_bad $rel($n)"; fi
done
t_assert_eq "path strings appear only on definition lines" "" "${path_bad# }"

# ---- 5. break to prove: each gate catches the thing it claims (on copies of one part, in the temp dir) ---------
SRC="$REPO_ROOT/$MUTATION_TARGET_REL"
if [ ! -f "$SRC" ]; then
  t_fail "mutation target exists" "$MUTATION_TARGET_REL"
else
  cp "$SRC" "$TMP_ROOT/m-ai.sh"
  # shellcheck disable=SC2016
  printf 'k=${ANTHROPIC_API_KEY:-}\n' >> "$TMP_ROOT/m-ai.sh"
  mut_hits="$(scan_file_for_ai "$TMP_ROOT/m-ai.sh" | tr '\n' ' ')"
  if [ -n "$mut_hits" ]; then t_pass "mutant (an API key read added to a copy of a part) is caught: $mut_hits"; else t_fail "AI mutant not caught"; fi
  cp "$SRC" "$TMP_ROOT/m-ai2.sh"
  printf 'curl -s "https://%s/v1/messages" -d x\n' "api.anthropic.com" >> "$TMP_ROOT/m-ai2.sh"
  mut_hits="$(scan_file_for_ai "$TMP_ROOT/m-ai2.sh" | tr '\n' ' ')"
  if [ -n "$mut_hits" ]; then t_pass "mutant (an AI API host added to a copy of a part) is caught: $mut_hits"; else t_fail "AI host mutant not caught"; fi

  cp "$SRC" "$TMP_ROOT/m-tok.sh"
  printf 'tok=%s\n' "$(printf 'A%.0s' $(seq 1 43))" >> "$TMP_ROOT/m-tok.sh"
  if [ -n "$(token_hit "$TMP_ROOT/m-tok.sh")" ]; then t_pass "mutant (a 43-character literal added to a copy of a part) is caught"; else t_fail "token mutant not caught"; fi
  t_assert_eq "the unmutated part holds no token-shaped literal (the mutant above is the only difference)" "" "$(token_hit "$SRC")"

  cp "$SRC" "$TMP_ROOT/m-path.sh"
  printf 'cat "/etc/some-file"\n' >> "$TMP_ROOT/m-path.sh"
  t_assert_eq "mutant (a path string outside a definition line) is caught" "$(( $(path_bad_count "$SRC") + 1 ))" "$(path_bad_count "$TMP_ROOT/m-path.sh")"
  cp "$SRC" "$TMP_ROOT/m-path-def.sh"
  printf 'SOME_PATH_FOR_TEST="/etc/some-file"\n' >> "$TMP_ROOT/m-path-def.sh"
  t_assert_eq "a path string on a definition line is not counted (the rule is the definition line, not the string)" "$(path_bad_count "$SRC")" "$(path_bad_count "$TMP_ROOT/m-path-def.sh")"
fi

t_summary notify-hygiene
