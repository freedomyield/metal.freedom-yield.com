#!/usr/bin/env bash
# tests/safe-broadcast/test-safe-broadcast-token-default.sh — where gate 2 of
# bin/safe-broadcast looks for the operator token when no override is given
# (W6b, 2026-12-08): the transition work dir under the LOGIN home
# (scripts/lib/transition-work-dir.sh), never /tmp, never the keystore HOME.
#
# CHAIN: none. proton-cli and curl are stubs (sb-harness.sh); nothing is signed
#        or sent. The login home is made up: an `id` PATH stub answers "+" for
#        `id -un`, so `~+` (bash) is the current dir = the fake login home. HOME is
#        a different dir (a keystore-dir-like HOME must not move the token).
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Cases (the name of each function is the case):
#   t_sb_token_default_work_dir   no override: a fresh token in the work dir passes gate 2;
#                                 a token only under HOME, or only in a stray dir, is refused
#                                 (exit 3, no push)
#   t_sb_token_unresolvable       the login home cannot be resolved -> exit 3, no push
#   t_sb_token_override_kept      FYD_BROADCAST_TOKEN_FILE still decides when it is set
#
# Usage: bash tests/safe-broadcast/test-safe-broadcast-token-default.sh
# Exit:  0 all pass / 1 any fail
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck source=tests/safe-broadcast/sb-harness.sh
. "$HERE/sb-harness.sh"   # sources tests/lib/tmpdir-guard.sh before any HOME change
sbh_init
trap 'cd / && tg_remove_tmpdir "$SBH_T"' EXIT
T="$SBH_T"
# shellcheck source=tests/lib/assert.sh
. "$ROOT/tests/lib/assert.sh"
# shellcheck source=scripts/lib/operator-paths.sh
. "$ROOT/scripts/lib/operator-paths.sh"

unset FYD_BROADCAST_TOKEN_FILE   # the harness sets it; this suite is about the default
sbh_tree "$T/tree" "$ROOT/bin/safe-broadcast"
W="$T/tree/bin/safe-broadcast"
LOGIN="$T/login"
KEYHOME="$T/home"   # the harness HOME: stands for a keystore dir
WORK_DIR="$LOGIN/$FYD_TRANSITION_WORK_DIR_REL"
TOKEN_NAME="${FYD_BROADCAST_TOKEN_REL##*/}"
IDABS="$T/id-abs"; IDEMPTY="$T/id-empty"
mkdir -p "$IDABS" "$IDEMPTY"
printf '#!/bin/sh\ncase "${1:-}" in -un) echo "+" ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "$IDABS/id"
printf '#!/bin/sh\ncase "${1:-}" in -un) exit 0 ;; *) exec %s "$@" ;; esac\n' "$(command -v id)" > "$IDEMPTY/id"
chmod 755 "$IDABS/id" "$IDEMPTY/id"
TT='{"chain":"testnet-a"}'
TEST_ARGS=(--tx="$T/tx-c3.json" --chain=testnet-a --non-interactive)

fresh_login() { rm -rf "$LOGIN"; mkdir -p "$LOGIN/$FYD_PROJECT_CONFIG_REL"; sbh_reset; }
put_token() { # <path> — a fresh bound token (parent made 700, file 600)
	mkdir -p "$(dirname "$1")" && chmod 700 "$(dirname "$1")" && ( umask 077 && printf '%s' "$TT" > "$1" )
}
# run_wrapper <id stub dir> [VAR=value ...] — from the fake login home; sets SBH_RC and $T/out, $T/err
run_wrapper() {
	local idstub="$1"; shift
	cd "$LOGIN" || return 1
	sbh_run - '' "$W" "PATH=$idstub:$PATH" ${1+"$@"} -- "${TEST_ARGS[@]}"
	cd / || return 1
}
pushes() { grep -cF 'transaction:push' "$SBH_CALLS"; }
check() { # <name> <want rc> <want pushes> [stderr word]
	local name="$1" want="$2" wantp="$3" word="${4:-}" why=""
	[ "$SBH_RC" = "$want" ] || why="rc=$SBH_RC want $want ($(tr '\n' '|' < "$T/err" | cut -c1-200))"
	[ -n "$why" ] || [ "$(pushes)" = "$wantp" ] || why="push calls=$(pushes) want $wantp"
	if [ -z "$why" ] && [ -n "$word" ] && ! grep -qF -- "$word" "$T/err"; then why="stderr lacks: $word"; fi
	if [ -z "$why" ]; then t_pass "$name"; else t_fail "$name" "$why"; fi
}

# t_sb_token_default_work_dir
fresh_login; put_token "$WORK_DIR/$TOKEN_NAME"
run_wrapper "$IDABS"
check "t_sb_token_default_work_dir: fresh token in the work dir -> gate 2 passes, one push" 0 1
fresh_login; put_token "$KEYHOME/$FYD_BROADCAST_TOKEN_REL"
run_wrapper "$IDABS"
check "t_sb_token_default_work_dir: token only under HOME (the keystore dir) -> exit 3, no push" 3 0 "operator token missing"
fresh_login; put_token "$LOGIN/stray/$TOKEN_NAME"
run_wrapper "$IDABS"
check "t_sb_token_default_work_dir: token only in a stray dir -> exit 3, no push" 3 0 "operator token missing"
fresh_login
run_wrapper "$IDABS"
check "t_sb_token_default_work_dir: no token anywhere -> exit 3, no push" 3 0 "operator token missing"

# t_sb_token_unresolvable: even with a fresh token where a bare `~` would have pointed
fresh_login; put_token "$KEYHOME/$FYD_BROADCAST_TOKEN_REL"; put_token "$WORK_DIR/$TOKEN_NAME"
run_wrapper "$IDEMPTY"
check "t_sb_token_unresolvable: login home cannot be resolved -> exit 3, no push, no fallback to HOME" 3 0 "could not be resolved"
# the libraries are not next to the wrapper: nothing can be resolved -> exit 3
rm -f "$T/tree/scripts/lib/transition-work-dir.sh"
fresh_login; put_token "$WORK_DIR/$TOKEN_NAME"
run_wrapper "$IDABS"
check "t_sb_token_unresolvable: the work-dir library is missing -> exit 3, no push" 3 0 "could not be resolved"
cp "$ROOT/scripts/lib/transition-work-dir.sh" "$T/tree/scripts/lib/"

# t_sb_token_override_kept
fresh_login; put_token "$T/elsewhere/tok"
run_wrapper "$IDABS" "FYD_BROADCAST_TOKEN_FILE=$T/elsewhere/tok"
check "t_sb_token_override_kept: FYD_BROADCAST_TOKEN_FILE decides, no work dir needed" 0 1
fresh_login; put_token "$WORK_DIR/$TOKEN_NAME"
run_wrapper "$IDABS" "FYD_BROADCAST_TOKEN_FILE=$T/elsewhere/absent"
check "t_sb_token_override_kept: an override naming a missing file is not replaced by the work dir" 3 0 "operator token missing"

echo "---"
t_summary safe-broadcast-token-default
