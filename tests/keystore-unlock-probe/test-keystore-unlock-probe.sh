#!/usr/bin/env bash
# tests/keystore-unlock-probe/test-keystore-unlock-probe.sh — contract suite for
# scripts/lib/keystore-unlock-probe.sh and scripts/check-keystore-unlocked.sh
# (7c hardening W1; spec 2026-12-07-anchor-7c-hardening-design §4.3, §8.3).
#
# CHAIN: none. `proton` and `timeout` are stubs first on a private PATH; the
#        real keystore is never read (HOME is a made-up dir under the work dir).
# PRIME_DIRECTIVE: TESTNET-FIRST — safe (the code under test only reads).
# Case names start with t_ and map to the plan's Task W1 list.
# ok/bad always return 0, so `cond && ok || bad` is a safe if/else here.
# SC2016: the bash -c bodies are single-quoted on purpose ($1 is the child's).
# shellcheck disable=SC2015,SC2016
set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"

WORK="$(tg_make_tmpdir ksp "${TMPDIR:-/tmp}")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
export TMPDIR="$WORK" # the library holds a stderr file here too
trap 'tg_remove_tmpdir "$WORK"' EXIT
LIB="$REPO_ROOT/scripts/lib/keystore-unlock-probe.sh"
CLI="$REPO_ROOT/scripts/check-keystore-unlocked.sh"
# shellcheck source=../../scripts/lib/operator-paths.sh
. "$REPO_ROOT/scripts/lib/operator-paths.sh"

# ---- private PATHs -----------------------------------------------------------
# TOOLS holds only the real tools the code under test needs, so a test can
# leave `timeout` or `proton` out of PATH even when the host has them.
TOOLS="$WORK/tools"
STUBS="$WORK/stubs"
mkdir -p "$TOOLS" "$STUBS"
for tool in bash grep tr wc mktemp rm cat sed id dirname env head sort; do
	real="$(command -v "$tool")" && ln -s "$real" "$TOOLS/$tool"
done

# proton stub: STUB_KEYLIST_MODE picks the answer; records stdin and HOME.
cat > "$STUBS/proton" <<'STUB'
#!/bin/bash
cat > "$KSP_T_WORK/proton.stdin"
printf '%s\n' "${HOME:-unset}" > "$KSP_T_WORK/proton.home"
printf '%s\n' "$*" >> "$KSP_T_WORK/proton.args"
case "${STUB_KEYLIST_MODE:-open}" in
	open) printf 'PUB_K1_aaaaaaaaaaaaaaaa\nPUB_K1_bbbbbbbbbbbbbbbb\nEOSccccccccccccccc\n'; exit 0 ;;
	no_keys) exit 0 ;;
	prompt_with_keys) printf 'PUB_K1_aaaaaaaaaaaaaaaa\nPUB_K1_bbbbbbbbbbbbbbbb\n'; printf 'Enter Password: \n' >&2; exit 0 ;;
	prompt_stdout) printf 'PUB_K1_aaaaaaaaaaaaaaaa\nEnter PASSWORD:\n'; exit 0 ;;
	rc2) printf 'PUB_K1_aaaaaaaaaaaaaaaa\n'; exit 2 ;;
esac
exit 99
STUB
# timeout stub: logs the duration. STUB_TIMEOUT_RC set => the command runs (so it
# may already have printed keys), then the stub ends with that rc, as a real
# timeout does when it has had to stop a command that printed and then hung.
cat > "$STUBS/timeout" <<'STUB'
#!/bin/bash
printf '%s\n' "$1" > "$KSP_T_WORK/timeout.arg"
shift
if [ -n "${STUB_TIMEOUT_RC:-}" ]; then "$@"; exit "$STUB_TIMEOUT_RC"; fi
exec "$@"
STUB
chmod +x "$STUBS/proton" "$STUBS/timeout"
export KSP_T_WORK="$WORK"

# run_lib <PATH> <mode> — source the lib in a bash with that PATH, call the
# function, print "rc=<n>" then stdout / stderr in their own files.
run_lib() { # <path> <mode> [timeout-rc]
	: > "$WORK/proton.args"; rm -f "$WORK/proton.stdin" "$WORK/proton.home"
	STUB_KEYLIST_MODE="$2" STUB_TIMEOUT_RC="${3:-}" PATH="$1" \
		"$TOOLS/bash" -c '. "$1"; ksp_keystore_is_unlocked' _ "$LIB" > "$WORK/out" 2> "$WORK/err"
	LIB_RC=$?
	LIB_OUT="$(cat "$WORK/out")"
	LIB_ERR="$(cat "$WORK/err")"
}
FULL="$STUBS:$TOOLS"

# ---- library ----------------------------------------------------------------
run_lib "$FULL" open
{ [ "$LIB_RC" -eq 0 ] && [ "$LIB_OUT" = "3" ]; } && t_pass "t_unlocked rc 0 and stdout is the key count" \
	|| t_fail "t_unlocked rc 0 and stdout is the key count" "rc=$LIB_RC out=$LIB_OUT"
t_assert_eq "t_unlocked the upper limit is the defined 15 s" "15" "$(cat "$WORK/timeout.arg" 2>/dev/null)"
t_assert_eq "t_unlocked key:list is the only proton call" "key:list" "$(cat "$WORK/proton.args")"

run_lib "$FULL" open 124
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_timeout rc 124 -> rc 1, no stdout" \
	|| t_fail "t_timeout rc 124 -> rc 1, no stdout" "rc=$LIB_RC out=$LIB_OUT"
printf '%s' "$LIB_ERR" | grep -q '^keystore-unlock-probe: ' && t_pass "t_timeout reason line on stderr" \
	|| t_fail "t_timeout reason line on stderr" "err=$LIB_ERR"

run_lib "$FULL" rc2
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_rc_nonzero proton rc 2 (keys printed) -> rc 1" \
	|| t_fail "t_rc_nonzero proton rc 2 (keys printed) -> rc 1" "rc=$LIB_RC out=$LIB_OUT"

run_lib "$FULL" no_keys
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_rc0_no_keys rc 0 with no keys -> rc 1" \
	|| t_fail "t_rc0_no_keys rc 0 with no keys -> rc 1" "rc=$LIB_RC out=$LIB_OUT"

run_lib "$FULL" prompt_with_keys
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_prompt_with_keys keys + prompt on stderr -> rc 1" \
	|| t_fail "t_prompt_with_keys keys + prompt on stderr -> rc 1" "rc=$LIB_RC out=$LIB_OUT"
run_lib "$FULL" prompt_stdout
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_prompt_with_keys keys + upper-case prompt on stdout -> rc 1" \
	|| t_fail "t_prompt_with_keys keys + upper-case prompt on stdout -> rc 1" "rc=$LIB_RC out=$LIB_OUT"

run_lib "$TOOLS" open
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_no_timeout_bin neither timeout nor proton in PATH -> rc 1" \
	|| t_fail "t_no_timeout_bin neither timeout nor proton in PATH -> rc 1" "rc=$LIB_RC out=$LIB_OUT"
# a PATH with a proton stub but no timeout
mkdir -p "$WORK/only-proton" && cp "$STUBS/proton" "$WORK/only-proton/proton"
run_lib "$WORK/only-proton:$TOOLS" open
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ] && [ ! -e "$WORK/proton.stdin" ]; } && t_pass "t_no_timeout_bin proton present, timeout absent -> rc 1, proton not run" \
	|| t_fail "t_no_timeout_bin proton present, timeout absent -> rc 1, proton not run" "rc=$LIB_RC out=$LIB_OUT"
# a PATH with a timeout stub but no proton
mkdir -p "$WORK/only-timeout" && cp "$STUBS/timeout" "$WORK/only-timeout/timeout"
run_lib "$WORK/only-timeout:$TOOLS" open
{ [ "$LIB_RC" -eq 1 ] && [ -z "$LIB_OUT" ]; } && t_pass "t_no_proton_bin no proton in PATH -> rc 1" \
	|| t_fail "t_no_proton_bin no proton in PATH -> rc 1" "rc=$LIB_RC out=$LIB_OUT"

run_lib "$FULL" open
t_assert_eq "t_stdin_closed proton read nothing from stdin" "0" "$(wc -c < "$WORK/proton.stdin" | tr -d ' ')"

# the library never kills a caller that runs under set -euo pipefail
FAILS_SAFE="$(PATH="$FULL" STUB_KEYLIST_MODE=no_keys "$TOOLS/bash" -c 'set -euo pipefail; . "$1"; ksp_keystore_is_unlocked >/dev/null 2>&1 || echo survived' _ "$LIB")"
t_assert_eq "t_rc0_no_keys a caller under set -euo pipefail survives rc 1" "survived" "$FAILS_SAFE"
t_assert_eq "t_loaded the load marker is 1" "1" "$("$TOOLS/bash" -c '. "$1"; printf %s "$KSP_LOADED"' _ "$LIB")"

# ---- CLI --------------------------------------------------------------------
# run_cli <mode> <caller HOME> <args...> — exit code in CLI_RC, streams in CLI_OUT/CLI_ERR.
run_cli() {
	local mode="$1" callerhome="$2"
	shift 2
	rm -f "$WORK/proton.stdin" "$WORK/proton.home"
	STUB_KEYLIST_MODE="$mode" STUB_TIMEOUT_RC="" HOME="$callerhome" PATH="$FULL" \
		"$TOOLS/bash" "$CLI" "$@" > "$WORK/out" 2> "$WORK/err"
	CLI_RC=$?
	CLI_OUT="$(cat "$WORK/out")"
	CLI_ERR="$(cat "$WORK/err")"
}
CALLER_HOME="$WORK/home-of-the-caller/$FYD_KEYSTORE_TESTNET_REL"

run_cli open "$CALLER_HOME" --chain=mainnet-a
case "$(cat "$WORK/proton.home")" in
	*"/$FYD_KEYSTORE_MAINNET_REL") t_pass "t_cli_home_from_chain mainnet-a -> proton saw the mainnet keystore HOME" ;;
	*) t_fail "t_cli_home_from_chain mainnet-a -> proton saw the mainnet keystore HOME" "home=$(cat "$WORK/proton.home")" ;;
esac
run_cli open "$WORK/home-of-the-caller/$FYD_KEYSTORE_MAINNET_REL" --chain=testnet-a
case "$(cat "$WORK/proton.home")" in
	*"/$FYD_KEYSTORE_TESTNET_REL") t_pass "t_cli_home_from_chain testnet-a -> proton saw the testnet keystore HOME" ;;
	*) t_fail "t_cli_home_from_chain testnet-a -> proton saw the testnet keystore HOME" "home=$(cat "$WORK/proton.home")" ;;
esac

run_cli open "$CALLER_HOME" --chain=mainnet-a
{ [ "$CLI_RC" -eq 0 ] && [ "$CLI_OUT" = "UNLOCKED keystore=mainnet keys=3" ]; } && t_pass "t_cli_exit_codes unlocked mainnet -> 0 and the UNLOCKED line" \
	|| t_fail "t_cli_exit_codes unlocked mainnet -> 0 and the UNLOCKED line" "rc=$CLI_RC out=$CLI_OUT"
run_cli open "$CALLER_HOME" --chain=testnet-a
{ [ "$CLI_RC" -eq 0 ] && [ "$CLI_OUT" = "UNLOCKED keystore=testnet keys=3" ]; } && t_pass "t_cli_exit_codes unlocked testnet -> 0 and the UNLOCKED line" \
	|| t_fail "t_cli_exit_codes unlocked testnet -> 0 and the UNLOCKED line" "rc=$CLI_RC out=$CLI_OUT"
run_cli prompt_with_keys "$CALLER_HOME" --chain=mainnet-a
{ [ "$CLI_RC" -eq 2 ] && [ -z "$CLI_OUT" ]; } && t_pass "t_cli_exit_codes locked -> 2, stdout empty" \
	|| t_fail "t_cli_exit_codes locked -> 2, stdout empty" "rc=$CLI_RC out=$CLI_OUT"
printf '%s' "$CLI_ERR" | grep -qi 'locked or unreadable' && ! printf '%s' "$CLI_ERR" | grep -q 'proton ' \
	&& t_pass "t_cli_exit_codes locked -> stderr asks the operator to unlock, names no proton command" \
	|| t_fail "t_cli_exit_codes locked -> stderr asks the operator to unlock, names no proton command" "err=$CLI_ERR"
run_cli no_keys "$CALLER_HOME" --chain=mainnet-a
t_assert_eq "t_cli_exit_codes no keys listed -> 2" "2" "$CLI_RC"
run_cli open "$CALLER_HOME" --chain=x
t_assert_eq "t_cli_exit_codes --chain=x -> 1" "1" "$CLI_RC"
run_cli open "$CALLER_HOME"
t_assert_eq "t_cli_exit_codes no argument -> 1" "1" "$CLI_RC"
run_cli open "$CALLER_HOME" --chain=mainnet-a --chain=testnet-a
t_assert_eq "t_cli_exit_codes two --chain -> 1" "1" "$CLI_RC"
{ [ -f "$CLI" ] && [ ! -e "$WORK/proton.home" ]; } && t_pass "t_cli_exit_codes a usage error runs no proton" \
	|| t_fail "t_cli_exit_codes a usage error runs no proton"

# ---- read-only ---------------------------------------------------------------
# A missing file must not look like "no hits": both files have to exist first.
if [ ! -f "$LIB" ] || [ ! -f "$CLI" ]; then
	t_fail "t_cli_readonly_grep no broadcast / unlock / lock words in the library and the script" "a file to grep is missing"
elif grep -nE 'transaction:push|proton action|key:unlock|key:lock' "$LIB" "$CLI" > "$WORK/readonly.hits"; then
	t_fail "t_cli_readonly_grep no broadcast / unlock / lock words in the library and the script" "$(wc -l < "$WORK/readonly.hits" | tr -d ' ') hit(s)"
else
	t_pass "t_cli_readonly_grep no broadcast / unlock / lock words in the library and the script"
fi
head -10 "$CLI" | grep -qF '# PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).' && head -10 "$CLI" | grep -qF 'CHAIN: none — READ ONLY' \
	&& t_pass "t_cli_readonly_grep the script's first 10 lines carry the two marks" \
	|| t_fail "t_cli_readonly_grep the script's first 10 lines carry the two marks"

t_summary keystore-unlock-probe || :
if [ "$FAIL" -eq 0 ]; then echo "RESULT: PASS"; exit 0; fi
echo "RESULT: FAIL"; exit 1
