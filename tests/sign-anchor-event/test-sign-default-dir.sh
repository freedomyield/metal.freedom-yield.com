#!/usr/bin/env bash
# tests/sign-anchor-event/test-sign-default-dir.sh — where scripts/sign-anchor-event.sh
# writes its output fragment when neither --output= nor FY_SIGN_OUTPUT_DIR is given
# (W6b, 2026-12-08): the transition work dir under the LOGIN home
# (scripts/lib/transition-work-dir.sh), never /tmp, never the keystore HOME.
#
# CHAIN: none — every case is --dry-run (the compose only; bin/safe-broadcast is
#        never reached, no proton, no network). The login home is made up: an `id`
#        PATH stub answers "+" for `id -un`, so `~+` (bash) is the current dir = the
#        fake login home. HOME is a different dir (a keystore-dir-like HOME).
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Cases (the name of each function is the case):
#   t_sign_default_dir_ensure   no override: the work dir is made 700 and the fragment is
#                               written 600 (also over an older 644 file); a work dir that is
#                               755 gets nothing written (WARN, exit unchanged, stdout intact);
#                               an unresolvable login home gets nothing written the same way
#   t_sign_default_override     --output= and FY_SIGN_OUTPUT_DIR do not make or check the work dir
#
# Usage: bash tests/sign-anchor-event/test-sign-default-dir.sh
# Exit:  0 all pass / 1 any fail
set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
# shellcheck source=tests/lib/assert.sh
. "${REPO_ROOT}/tests/lib/assert.sh"
# shellcheck source=scripts/lib/operator-paths.sh
. "${REPO_ROOT}/scripts/lib/operator-paths.sh"
SCRIPT="${REPO_ROOT}/scripts/sign-anchor-event.sh"
ANCHOR_SOURCE="${REPO_ROOT}/public/api/anchor-source.example.json"

T="$(tg_make_tmpdir fya-sign-default-dir)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'cd / && chmod -R u+rwx "$T" 2>/dev/null; tg_remove_tmpdir "$T"' EXIT
LOGIN="$T/login"
KEYHOME="$T/keyhome"
CFG="$T/cfg"
IDABS="$T/id-abs"; IDEMPTY="$T/id-empty"
mkdir -p "$KEYHOME" "$CFG" "$IDABS" "$IDEMPTY"
printf '%s\n' fakeanchor12 > "$CFG/xpr-account"
printf '%s\n' fakesink1 > "$CFG/anchor-sink"
printf '%s\n' "0.0001 XPR" > "$CFG/xpr-quantity"
printf '#!/bin/sh\ncase "${1:-}" in -un) echo "+" ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "$IDABS/id"
printf '#!/bin/sh\ncase "${1:-}" in -un) exit 0 ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "$IDEMPTY/id"
chmod 755 "$IDABS/id" "$IDEMPTY/id"
WORK_DIR="$LOGIN/$FYD_TRANSITION_WORK_DIR_REL"
OUT_NAME="fya-testnet-sign-output.json"

stat_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }
fresh_login() { chmod -R u+rwx "$LOGIN" 2>/dev/null; rm -rf "$LOGIN"; mkdir -p "$LOGIN/$FYD_PROJECT_CONFIG_REL"; }
# run_sign <id stub dir> [extra args...] — from the fake login home, no FY_SIGN_OUTPUT_DIR; sets RC, $T/out, $T/err
run_sign() {
	local idstub="$1"; shift
	( cd "$LOGIN" && env -u FY_SIGN_OUTPUT_DIR PATH="$idstub:$PATH" HOME="$KEYHOME" FY_CONFIG_DIR="$CFG" \
		bash "$SCRIPT" --chain=testnet-a --anchor-source="$ANCHOR_SOURCE" --dry-run ${1+"$@"} >"$T/out" 2>"$T/err" )
	RC=$?
}
expect() { # <name> <condition result 0/1> [why]
	if [ "$2" -eq 0 ]; then t_pass "$1"; else t_fail "$1" "${3:-}"; fi
}

# t_sign_default_dir_ensure
fresh_login
run_sign "$IDABS"
expect "t_sign_default_dir_ensure: the dry-run still succeeds (exit 0)" "$([ "$RC" -eq 0 ]; echo $?)" "rc=$RC: $(head -c 300 "$T/err")"
expect "t_sign_default_dir_ensure: the work dir was made, mode 700" "$([ "$(stat_mode "$WORK_DIR")" = 700 ]; echo $?)" "mode=$(stat_mode "$WORK_DIR")"
expect "t_sign_default_dir_ensure: the fragment is in the work dir, mode 600" "$([ "$(stat_mode "$WORK_DIR/$OUT_NAME")" = 600 ]; echo $?)" "mode=$(stat_mode "$WORK_DIR/$OUT_NAME")"
expect "t_sign_default_dir_ensure: the fragment equals stdout" "$(cmp -s "$T/out" "$WORK_DIR/$OUT_NAME"; echo $?)"
expect "t_sign_default_dir_ensure: nothing was written under the keystore HOME" "$([ -z "$(ls -A "$KEYHOME")" ]; echo $?)"

fresh_login; mkdir -p "$WORK_DIR"; chmod 700 "$WORK_DIR"; printf 'old\n' > "$WORK_DIR/$OUT_NAME"; chmod 644 "$WORK_DIR/$OUT_NAME"
run_sign "$IDABS"
expect "t_sign_default_dir_ensure: an older 644 fragment is replaced and ends 600" "$([ "$RC" -eq 0 ] && [ "$(stat_mode "$WORK_DIR/$OUT_NAME")" = 600 ] && cmp -s "$T/out" "$WORK_DIR/$OUT_NAME"; echo $?)" "rc=$RC mode=$(stat_mode "$WORK_DIR/$OUT_NAME")"

fresh_login; mkdir -p "$WORK_DIR"; chmod 755 "$WORK_DIR"
run_sign "$IDABS"
expect "t_sign_default_dir_ensure: work dir 755 -> exit unchanged (0), stdout still the fragment" "$([ "$RC" -eq 0 ] && jq -e .tx "$T/out" >/dev/null 2>&1; echo $?)" "rc=$RC"
expect "t_sign_default_dir_ensure: work dir 755 -> nothing is written into it" "$([ -z "$(ls -A "$WORK_DIR")" ]; echo $?)"
expect "t_sign_default_dir_ensure: work dir 755 -> a WARN says the fragment was not written" "$(grep -q '^WARN' "$T/err"; echo $?)" "$(head -c 300 "$T/err")"
expect "t_sign_default_dir_ensure: work dir 755 -> it is not repaired (still 755)" "$([ "$(stat_mode "$WORK_DIR")" = 755 ]; echo $?)"

fresh_login
run_sign "$IDEMPTY"
expect "t_sign_default_dir_ensure: login home unresolvable -> exit unchanged (0), WARN, no work dir anywhere" \
	"$([ "$RC" -eq 0 ] && grep -q '^WARN' "$T/err" && [ ! -e "$WORK_DIR" ] && [ -z "$(ls -A "$KEYHOME")" ]; echo $?)" "rc=$RC: $(head -c 300 "$T/err")"

# t_sign_default_override
fresh_login; mkdir -p "$T/explicit"
run_sign "$IDABS" --output="$T/explicit/frag.json"
expect "t_sign_default_override: --output= writes there and does not make the work dir" \
	"$([ "$RC" -eq 0 ] && cmp -s "$T/out" "$T/explicit/frag.json" && [ ! -e "$WORK_DIR" ]; echo $?)" "rc=$RC"
fresh_login; mkdir -p "$T/envdir"
( cd "$LOGIN" && PATH="$IDABS:$PATH" HOME="$KEYHOME" FY_CONFIG_DIR="$CFG" FY_SIGN_OUTPUT_DIR="$T/envdir" \
	bash "$SCRIPT" --chain=testnet-a --anchor-source="$ANCHOR_SOURCE" --dry-run >"$T/out" 2>"$T/err" )
RC=$?
expect "t_sign_default_override: FY_SIGN_OUTPUT_DIR writes there and does not make the work dir" \
	"$([ "$RC" -eq 0 ] && cmp -s "$T/out" "$T/envdir/$OUT_NAME" && [ ! -e "$WORK_DIR" ]; echo $?)" "rc=$RC"

echo "---"
t_summary sign-default-dir
