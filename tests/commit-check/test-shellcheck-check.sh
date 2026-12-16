#!/usr/bin/env bash
# test-shellcheck-check.sh — suite for scripts/commit-check/checks/shellcheck.sh.
#
# CHAIN: none. Throwaway trees under a temp dir; the real shellcheck is used for
#        findings, a fake one (first on PATH) for exit 2 / non-JSON / absent cases.
#
# MUTANTS: COMMIT_CHECK_SRC_ROOT=<dir> uses the check script from <dir>.
#
# Usage:  bash tests/commit-check/test-shellcheck-check.sh
# Exit:   0 all pass / 1 any fail

set -u
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="${COMMIT_CHECK_SRC_ROOT:-$REPO_ROOT}"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
. "${REPO_ROOT}/tests/lib/assert.sh"

[ -f "$SRC/scripts/commit-check/checks/shellcheck.sh" ] || { echo "FATAL: missing the check" >&2; exit 1; }
for tool in jq shellcheck awk; do
	command -v "$tool" >/dev/null 2>&1 || { echo "FATAL: $tool not on PATH" >&2; exit 1; }
done
T="$(tg_make_tmpdir shellcheck-check-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

TREE="$T/tree"
OUT="$T/out.txt"
UNUSED='#!/usr/bin/env bash
unused_var=1
echo hi
'
CLEAN='#!/usr/bin/env bash
echo hi
'
new_tree() {
	rm -rf "$TREE" "$T/fakebin"
	mkdir -p "$TREE/scripts/commit-check/checks" "$TREE/.githooks"
	cp "$SRC/scripts/commit-check/checks/shellcheck.sh" "$TREE/scripts/commit-check/checks/"
	printf '%s' "$CLEAN" >"$TREE/scripts/ok.sh"
	printf '# header\n' >"$TREE/scripts/commit-check/shellcheck-baseline.tsv"
}
baseline() { printf '%s\t%s\t%s\t%s\n' "$@" >>"$TREE/scripts/commit-check/shellcheck-baseline.tsv"; }
run_check() { PATH="${CHECK_PATH:-$PATH}" bash "$TREE/scripts/commit-check/checks/shellcheck.sh" >"$OUT" 2>&1; }
want() { # <name> <want rc>
	run_check
	local rc=$?
	if [ "$rc" = "$2" ]; then t_pass "$1"; else t_fail "$1" "want rc=$2 got rc=$rc: $(tail -3 "$OUT" | tr '\n' '|')"; fi
}
fake_shellcheck() { # <shell body>
	mkdir -p "$T/fakebin"
	printf '#!/usr/bin/env bash\n%s\n' "$1" >"$T/fakebin/shellcheck"
	chmod +x "$T/fakebin/shellcheck"
	CHECK_PATH="$T/fakebin:$PATH"
}

new_tree; CHECK_PATH=""
want "S a clean tree with an empty list -> green" 0

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"
want "S a new warning that is not in the list -> red" 1

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; baseline scripts/new.sh SC2034 1 "kept on purpose"
want "S the same warning listed with its count -> green" 0

new_tree; CHECK_PATH=""; printf '%s%s' "$UNUSED" 'other=2
' >"$TREE/scripts/new.sh"; baseline scripts/new.sh SC2034 1 "kept on purpose"
want "S more findings than listed (2 > 1) -> red" 1

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; baseline scripts/new.sh SC2034 5 "was five once"
want "S fewer findings than listed -> green" 0

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; printf 'scripts/new.sh\tSC2034\t1\t\n' >>"$TREE/scripts/commit-check/shellcheck-baseline.tsv"
want "S a list line with an empty reason -> red" 1

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; printf 'scripts/new.sh\tSC2034\t1\t   \n' >>"$TREE/scripts/commit-check/shellcheck-baseline.tsv"
want "S a list line whose reason is only spaces -> red" 1

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; printf 'scripts/new.sh\tSC2034\t1\n' >>"$TREE/scripts/commit-check/shellcheck-baseline.tsv"
want "S a list line with three fields -> red" 1

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; baseline scripts/new.sh SC2034 one "reason"
want "S a list line with a non-numeric count -> red" 1

new_tree; CHECK_PATH=""; printf '%s' "$UNUSED" >"$TREE/scripts/new.sh"; baseline scripts/new.sh 2034 1 "reason"
want "S a list line whose rule is not SC<number> -> red" 1

new_tree; CHECK_PATH=""; baseline scripts/ok.sh SC2034 1 "reason"; baseline scripts/ok.sh SC2034 1 "reason again"
want "S a (file, rule) listed twice -> red" 1

new_tree; CHECK_PATH=""; rm "$TREE/scripts/commit-check/shellcheck-baseline.tsv"
want "S the list is missing -> red" 1

# no shell file to look at: the check runs from a copy named *.bash, so that nothing matches *.sh
new_tree; CHECK_PATH=""; rm "$TREE/scripts/ok.sh"
mv "$TREE/scripts/commit-check/checks/shellcheck.sh" "$TREE/scripts/commit-check/checks/shellcheck.bash"
bash "$TREE/scripts/commit-check/checks/shellcheck.bash" >"$OUT" 2>&1
rc=$?
if [ "$rc" = 1 ] && grep -q "no shell files" "$OUT"; then t_pass "S no shell file to look at -> red"; else t_fail "S no shell file to look at -> red" "rc=$rc $(tail -2 "$OUT" | tr '\n' '|')"; fi

new_tree; mkdir -p "$T/nopath"; ln -s "$(command -v bash)" "$T/nopath/bash"; ln -s "$(command -v jq)" "$T/nopath/jq"
for t in awk find sort dirname mktemp rm cat tr sed grep head tail; do ln -sf "$(command -v $t)" "$T/nopath/$t"; done
CHECK_PATH="$T/nopath"
want "S shellcheck is not installed -> red" 1
if grep -q "shellcheck not found" "$OUT"; then t_pass "S ... for that reason"; else t_fail "S ... for that reason" "$(tail -2 "$OUT" | tr '\n' '|')"; fi

new_tree; fake_shellcheck 'echo "[]"; exit 2'
want "S shellcheck exits 2 -> red" 1
new_tree; fake_shellcheck 'echo "[]"; exit 4'
want "S shellcheck exits 4 -> red" 1
new_tree; fake_shellcheck 'echo "not json at all"; exit 0'
want "S shellcheck prints something that is not JSON -> red" 1
new_tree; fake_shellcheck 'echo "{\"a\":1}"; exit 0'
want "S shellcheck prints JSON that is not an array -> red" 1
new_tree; fake_shellcheck 'exit 0'
want "S shellcheck prints nothing -> red" 1
new_tree; fake_shellcheck 'echo "[]"; exit 0'
want "S a fake shellcheck printing [] and exiting 0 -> green" 0
new_tree; fake_shellcheck 'echo "[{\"file\":\"scripts/ok.sh\",\"code\":2034,\"level\":\"warning\"}]"; exit 1'
want "S a finding read from JSON that is not in the list -> red" 1
new_tree; fake_shellcheck 'echo "[{\"file\":\"scripts/ok.sh\",\"code\":2034,\"level\":\"warning\"}]"; exit 1'; baseline scripts/ok.sh SC2034 1 "reason"
want "S the same finding listed -> green" 0

# the check passes the flags the brief names
new_tree; fake_shellcheck 'echo "$*" >"'"$T"'/args.txt"; echo "[]"; exit 0'
run_check
if grep -q -- '-x -S warning -f json' "$T/args.txt"; then t_pass "S shellcheck is called with -x -S warning -f json"; else t_fail "S shellcheck is called with -x -S warning -f json" "$(cat "$T/args.txt" 2>/dev/null)"; fi

t_summary "shellcheck-check"
