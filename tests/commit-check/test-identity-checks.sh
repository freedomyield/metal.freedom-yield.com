#!/usr/bin/env bash
# test-identity-checks.sh — suite for the identity entries of scripts/commit-check/checks.list.
#
#   1. the real checks.list still has all 11 checks, and the three identity commands
#      are the ones the design names; a copy with a row removed, or with the
#      --require-sig-verify flag removed, is shown to be refused by the same judge.
#   2. each identity check goes red when its input is damaged, on a temp copy of the
#      tree (the real public/ is never touched):
#        (a) one character of a pinned file changed   -> identity-pins
#        (b) one byte of the ML-DSA signature changed -> identity-mldsa
#        (c) the ed25519 .sig changed                 -> identity-ed25519
#      Each check is first shown green on the undamaged copy.
#
# CHAIN: none. Needs OpenSSL >= 3.5 for (b) (ML-DSA); run inside the box otherwise.
#        A missing tool fails the suite; it never skips.
#
# MUTANTS: COMMIT_CHECK_SRC_ROOT=<dir> reads scripts/commit-check/checks.list from <dir>.
#
# Usage:  bash tests/commit-check/test-identity-checks.sh
# Exit:   0 all pass / 1 any fail

set -u
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="${COMMIT_CHECK_SRC_ROOT:-$REPO_ROOT}"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
. "${REPO_ROOT}/tests/lib/assert.sh"

LIST="$SRC/scripts/commit-check/checks.list"
[ -f "$LIST" ] || { echo "FATAL: missing $LIST" >&2; exit 1; }
for tool in git tar jq python3 openssl ssh-keygen; do
	command -v "$tool" >/dev/null 2>&1 || { echo "FATAL: $tool not on PATH (needed to run this suite)" >&2; exit 1; }
done
T="$(tg_make_tmpdir identity-checks-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

TAB="$(printf '\t')"
EXPECTED_NAMES="external-links identity-pins identity-mldsa json html internal-links compose caddyfile shellcheck identity-ed25519 repo-tests"
CMD_PINS="bash scripts/check-identity-pins.sh --mode=repo"
CMD_MLDSA="bash scripts/check-identity-pq.sh --require-sig-verify"
CMD_ED="bash scripts/commit-check/checks/identity-ed25519.sh"

# judge_list <file>: 0 when the list has the 11 names (each once) and the three identity commands as designed
judge_list() {
	local f="$1" names
	names="$(awk -F'\t' '$0 !~ /^#/ && $1 != "" { print $1 }' "$f" | tr '\n' ' ' | sed 's/ $//')"
	# every expected name appears exactly once (order is the list's own business)
	local n
	for n in $EXPECTED_NAMES; do
		[ "$(awk -F'\t' -v n="$n" '$1 == n' "$f" | wc -l | tr -d ' ')" = "1" ] || return 1
	done
	[ "$(printf '%s' "$names" | wc -w | tr -d ' ')" = "11" ] || return 1
	[ "$(awk -F'\t' '$1 == "identity-pins" { print $2 }' "$f")" = "$CMD_PINS" ] || return 1
	[ "$(awk -F'\t' '$1 == "identity-mldsa" { print $2 }' "$f")" = "$CMD_MLDSA" ] || return 1
	[ "$(awk -F'\t' '$1 == "identity-ed25519" { print $2 }' "$f")" = "$CMD_ED" ] || return 1
	[ "$(awk -F'\t' '$1 == "repo-tests" { n = NR } END { print n }' "$f")" = "$(grep -c -v '^#' "$f")" ] || return 1
	return 0
}

# ---- 1. the list -------------------------------------------------------------------
judge_list "$LIST"
t_assert_eq "1 the real checks.list has the 11 names and the identity commands as designed" 0 $?

for n in $EXPECTED_NAMES; do
	grep -v "^${n}${TAB}" "$LIST" >"$T/list-without"
	judge_list "$T/list-without"
	t_assert_eq "1 a list without '$n' is refused" 1 $?
done
sed "s/ --require-sig-verify//" "$LIST" >"$T/list-noflag"
judge_list "$T/list-noflag"
t_assert_eq "1 a list whose identity-mldsa lacks --require-sig-verify is refused" 1 $?
sed "s/--mode=repo/--mode=live/" "$LIST" >"$T/list-live"
judge_list "$T/list-live"
t_assert_eq "1 a list whose identity-pins is not --mode=repo is refused" 1 $?
{ cat "$LIST"; printf '%s\t%s\n' identity-pins "$CMD_PINS"; } >"$T/list-dup"
judge_list "$T/list-dup"
t_assert_eq "1 a list with a name twice is refused" 1 $?

# red <name> <rc> <text the output must contain>: non-zero AND the stated reason (not a crash)
red() {
	if [ "$2" -ne 0 ] && grep -q -- "$3" "$T/out.txt"; then t_pass "$1"; else t_fail "$1" "rc=$2 out=$(tail -3 "$T/out.txt" | tr '\n' '|')"; fi
}

# ---- 2. the checks on a damaged copy ------------------------------------------------
TREE="$T/tree"
fresh_tree() {
	rm -rf "$TREE"
	mkdir -p "$TREE"
	git -C "$REPO_ROOT" archive HEAD | tar -x -C "$TREE"
	# the check scripts under test (a broken copy, when COMMIT_CHECK_SRC_ROOT is set)
	cp -R "$SRC/scripts/commit-check/." "$TREE/scripts/commit-check/"
}
run_in_tree() { (cd "$TREE" && FY_REQUIRE_PQ=1 bash -c "$1" </dev/null >"$T/out.txt" 2>&1); }

fresh_tree
run_in_tree "$CMD_PINS"; t_assert_eq "2 identity-pins is green on the undamaged copy" 0 $?
run_in_tree "$CMD_MLDSA"; t_assert_eq "2 identity-mldsa is green on the undamaged copy" 0 $?
run_in_tree "$CMD_ED"; t_assert_eq "2 identity-ed25519 is green on the undamaged copy" 0 $?

# (a) a pinned file changes by one character. Take a pinned path from the manifest itself.
PINNED_REL="$(jq -r '.artifact_manifest | to_entries[] | select(.value.schema_sha256 != null) | .value.schema_path // empty' "$TREE/public/api/identity.json" | head -1)"
if [ -z "$PINNED_REL" ] || [ ! -f "$TREE/$PINNED_REL" ]; then
	PINNED_REL="public/api/cycle-history.schema.v1.json"
fi
if [ -f "$TREE/$PINNED_REL" ]; then
	printf ' ' >>"$TREE/$PINNED_REL"
	run_in_tree "$CMD_PINS"
	red "2a one character added to a pinned file ($PINNED_REL) -> identity-pins red" $? "MISMATCH"
else
	t_fail "2a a pinned file exists in the copy" "$PINNED_REL not found"
fi

# (b) one byte of the ML-DSA signature
fresh_tree
python3 - "$TREE/public/api/identity.json.mldsa87.sig" <<'PY'
import sys
p = sys.argv[1]
b = bytearray(open(p, "rb").read())
b[len(b) // 2] ^= 0x01
open(p, "wb").write(bytes(b))
PY
run_in_tree "$CMD_MLDSA"
red "2b one byte of identity.json.mldsa87.sig changed -> identity-mldsa red" $? "signature does not verify"

# (c) the ed25519 signature
fresh_tree
python3 - "$TREE/public/api/identity.json.sig" <<'PY'
import sys
p = sys.argv[1]
lines = open(p).read().split("\n")
# change one base64 character inside the body (not the BEGIN/END lines)
for i, l in enumerate(lines):
    if l and not l.startswith("-----"):
        c = l[10]
        lines[i] = l[:10] + ("B" if c != "B" else "C") + l[11:]
        break
open(p, "w").write("\n".join(lines))
PY
run_in_tree "$CMD_ED"
red "2c the ed25519 .sig changed -> identity-ed25519 red" $? "signature"
fresh_tree
rm "$TREE/public/api/identity.json.sig"
run_in_tree "$CMD_ED"
red "2c the ed25519 .sig removed -> identity-ed25519 red (no skip)" $? "missing"

t_summary "identity-checks"
