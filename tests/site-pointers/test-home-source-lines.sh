#!/usr/bin/env bash
# test-home-source-lines.sh — every home section's source line (site/_includes/home/*.njk)
# sets a sourcePointer that resolves under the gate's vocabulary.
#
# CHAIN: none — reads njk sources and public/api/ vocabulary; no build, no network.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Why: source-line.njk writes data-source-pointer="<sourcePointer>"; an empty value
# fails scripts/site/check-source-pointers.py (empty is the unsafe side) and the
# source drawer would have nothing to highlight.
#
# Usage: bash tests/site-pointers/test-home-source-lines.sh [<dir of home njk>]
#   The dir argument is for break-to-prove copies only (default: site/_includes/home).

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO_ROOT/tests/lib/assert.sh"
HOME_DIR="${1:-${REPO_ROOT}/site/_includes/home}"
CHECKER="${REPO_ROOT}/scripts/site/check-source-pointers.py"

# Prints "<file>\t<njk name>\t<sourceFile>\t<sourcePointer>\t<reason or ok>" per set line.
list_pointers() {
	python3 -I - "$CHECKER" "$REPO_ROOT" "$HOME_DIR" <<'PY'
import importlib.util, os, re, sys
checker, repo, home_dir = sys.argv[1:4]
spec = importlib.util.spec_from_file_location("check_source_pointers", checker)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
contract = mod.load_contract_module()
vocabulary, unreadable = mod.build_vocabulary(contract, repo)
pattern = re.compile(r'set sourceFile = "([^"]*)" %\}\{% set sourcePointer = "([^"]*)"')
for name in sorted(os.listdir(home_dir)):
    if not name.endswith(".njk"):
        continue
    with open(os.path.join(home_dir, name), encoding="utf-8") as handle:
        text = handle.read()
    for feed, pointer in pattern.findall(text):
        reason = mod.explain_failure(feed, pointer, vocabulary, unreadable)
        print("\t".join([name, feed, pointer, reason or "ok"]))
PY
}

ROWS="$(list_pointers)"
if [ -z "$ROWS" ]; then
	t_fail "found source lines in $HOME_DIR"
else
	t_pass "found source lines"
fi

# P1: every home pointer is non-empty and resolves.
BAD="$(printf '%s\n' "$ROWS" | awk -F'\t' 'NF && $4 != "ok" {print $1 " " $2 " [" $3 "] " $4}')"
if [ -z "$BAD" ]; then
	t_pass "P1: every home sourcePointer resolves"
else
	t_fail "P1: every home sourcePointer resolves" "$(printf '%s' "$BAD" | tr '\n' ';')"
fi

# P1b: the three sections that were empty now carry the chosen pointers.
expect_pointer() { # NJK FEED POINTER
	local got
	got="$(printf '%s\n' "$ROWS" | awk -F'\t' -v n="$1" -v f="$2" '$1 == n && $2 == f {print $3}')"
	t_assert_eq "P1b: $1 -> $3" "$3" "$got"
}
expect_pointer outage.njk known-outages.json /0/start
expect_pointer chain.njk anchor-history.jsonl /1/prev_anchor_tx_id
expect_pointer anchor.njk anchor-history.jsonl /0/dag_root_hash

# P2: the pointers that were already right do not change.
expect_pointer cycles.njk uptime-cycles.json /cycles
expect_pointer days.njk uptime-cycles.json /cycles/0/start_unix
expect_pointer network.njk validator.json /networkSize/totalValidators

t_summary home-source-lines
