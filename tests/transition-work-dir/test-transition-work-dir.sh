#!/usr/bin/env bash
# tests/transition-work-dir/test-transition-work-dir.sh — the transition's one
# work dir (scripts/lib/transition-work-dir.sh and scripts/transition-work-dir.sh).
#
# CHAIN: none — LOCAL FILES ONLY. PRIME_DIRECTIVE: TESTNET-FIRST — safe, no broadcast.
# Never runs proton and never touches the real ~/.config: every login home is a
# temp dir of this run. fyd_login_home reads the passwd database through `id -un`,
# which a test cannot point elsewhere, so each run redefines that one function in
# its own `bash -c` (fyd_login_home answers $TWD_FAKE_ANSWER). Two cases keep the
# real function instead: the real answer is only compared (no write), and an `id`
# stub names a user that does not exist or nobody.
#
# Cases (the name of each function is the case):
#   t_resolve_from_keystore_home   HOME = the mainnet keystore dir -> still under the login home
#   t_resolve_uses_login_home_fn   with the real fyd_login_home the path is <its answer>/<name>
#   t_resolve_no_side_effect       resolve creates nothing
#   t_resolve_unresolvable_home    login home not resolvable (relative / empty) -> non-zero, no stdout
#   t_ensure_creates_700           created dir is 700, stdout is the path
#   t_ensure_accepts_existing_700  an existing 700 dir of ours passes
#   t_ensure_refuses_755 / _symlink / _file / _dangling_symlink / _other_uid / _stat_unreadable
#   t_ensure_gnu_stat_form         a stat that only knows -c (GNU form) is read correctly (BSD hosts only; GNU hosts use it natively)
#   t_ensure_no_parent             no project config dir -> non-zero, parent not created
#   t_clean_removes_named          the 7 named files -> 0, dir gone
#   t_clean_keeps_unknown          an unknown file -> non-zero, it and the dir stay
#   t_clean_absent_ok              no dir -> 0
#   t_clean_refuses_755 / _symlink  nothing is removed
#   t_cli_usage                    no argument / an unknown word / extra argument -> 2
#   t_cli_ensure_clean             the entrance: ensure prints the path (0), clean exits 0
#   t_no_rm_rf                     no rm -r / rm -rf / -delete in the library and the script
#
# Usage: bash tests/transition-work-dir/test-transition-work-dir.sh
# Exit:  0 all pass / 1 any fail
set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
LIB="${TWD_LIB_UNDER_TEST:-${REPO_ROOT}/scripts/lib/transition-work-dir.sh}"
CLI="${TWD_CLI_UNDER_TEST:-${REPO_ROOT}/scripts/transition-work-dir.sh}"
PATHS_LIB="${REPO_ROOT}/scripts/lib/operator-paths.sh"
# shellcheck source=tests/lib/assert.sh
. "${REPO_ROOT}/tests/lib/assert.sh"
# shellcheck source=scripts/lib/operator-paths.sh
. "$PATHS_LIB"

WORK="$(tg_make_tmpdir twd-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
[ -n "$WORK" ] && [ -d "$WORK" ] || { echo "FATAL: could not create the temp work dir" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

REAL_ID="$(command -v id)"
STUBS="${WORK}/stubs"
mkdir -p "${STUBS}/other-uid" "${STUBS}/no-user" "${STUBS}/empty-user" "${STUBS}/no-stat" "${STUBS}/no-stat-mode" "${STUBS}/no-stat-uid"
printf '#!/bin/sh\ncase "$1" in -u) echo 4242 ;; *) exec %s "$@" ;; esac\n' "$REAL_ID" > "${STUBS}/other-uid/id"
printf '#!/bin/sh\necho zzw6anouser9\n' > "${STUBS}/no-user/id"
printf '#!/bin/sh\nexit 0\n' > "${STUBS}/empty-user/id"
printf '#!/bin/sh\nexit 1\n' > "${STUBS}/no-stat/stat"
# stat that cannot read only the mode / only the owner (everything else is the real stat)
REAL_STAT="$(command -v stat)"
printf '#!/bin/sh\ncase "$*" in *%%a*|*%%Lp*) exit 1 ;; esac\nexec %s "$@"\n' "$REAL_STAT" > "${STUBS}/no-stat-mode/stat"
printf '#!/bin/sh\ncase "$*" in *%%u*) exit 1 ;; esac\nexec %s "$@"\n' "$REAL_STAT" > "${STUBS}/no-stat-uid/stat"
chmod +x "${STUBS}"/*/*

# The expected tail of the dir, from the definition (never spelled here).
TAIL="${FYD_TRANSITION_WORK_DIR_REL}"
NAMED_RELS="$FYD_BROADCAST_TOKEN_REL $FYD_7A_PREVIEW_REL $FYD_MAINNET_DRYRUN_LOG_REL $FYD_MAINNET_SIGN_OUTPUT_REL $FYD_ANCHOR_HISTORY_COPY_REL $FYD_CYCLE_HISTORY_COPY_REL $FYD_INCIDENTS_NEXT_REL"

# new_home <case> — a fresh fake login home with the project config dir; prints it.
new_home() {
	mkdir -p "${WORK}/$1/home/${FYD_PROJECT_CONFIG_REL}" && printf '%s\n' "${WORK}/$1/home"
}
# lib_run <fake login home> <HOME for the run> <PATH prefix or -> <function> — stdout/stderr
# of the function; status is the function's. fyd_login_home is redefined.
lib_run() {
	local fake="$1" runhome="$2" pre="$3" fn="$4" p="$PATH"
	[ "$pre" = "-" ] || p="${pre}:${PATH}"
	env HOME="$runhome" TWD_FAKE_ANSWER="$fake" PATH="$p" bash -c '
		. "$1" || exit 70
		fyd_login_home() { printf "%s\n" "$TWD_FAKE_ANSWER"; }
		"$2"' _ "$LIB" "$fn"
}
mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }
# expect_refusal <case> <rc> <stdout> — non-zero and empty stdout.
expect_refusal() {
	if [ "$2" -ne 0 ] && [ -z "$3" ]; then t_pass "$1"; else t_fail "$1" "rc=$2 stdout=[$3]"; fi
}

t_resolve_from_keystore_home() {
	local h out rc
	h="$(new_home resolve-ks)"
	mkdir -p "${h}/${FYD_KEYSTORE_MAINNET_REL}"
	out="$(lib_run "$h" "${h}/${FYD_KEYSTORE_MAINNET_REL}" - fyd_resolve_transition_work_dir 2>/dev/null)"; rc=$?
	t_assert_eq "t_resolve_from_keystore_home (stdout)" "${h}/${TAIL}" "$out"
	t_assert_eq "t_resolve_from_keystore_home (rc)" "0" "$rc"
}
t_resolve_uses_login_home_fn() {
	local want got
	got="$(env -u TWD_FAKE_ANSWER bash -c '. "$1" && fyd_resolve_transition_work_dir' _ "$LIB" 2>/dev/null)"
	want="$(bash -c '. "$1" && fyd_login_home' _ "${REPO_ROOT}/scripts/lib/require-keystore-home.sh" 2>/dev/null)"
	want="${want}/${TAIL}"
	if [ -n "$got" ] && [ "$got" = "$want" ]; then t_pass "t_resolve_uses_login_home_fn"; else t_fail "t_resolve_uses_login_home_fn" "got=[$got] want=[$want]"; fi
}
t_resolve_no_side_effect() {
	local h
	h="$(new_home resolve-nse)"
	lib_run "$h" "$h" - fyd_resolve_transition_work_dir >/dev/null 2>&1
	if [ ! -e "${h}/${TAIL}" ] && [ ! -L "${h}/${TAIL}" ]; then t_pass "t_resolve_no_side_effect"; else t_fail "t_resolve_no_side_effect" "dir exists"; fi
}
t_resolve_unresolvable_home() {
	local out rc
	out="$(env -u TWD_FAKE_ANSWER PATH="${STUBS}/no-user:${PATH}" bash -c '. "$1" && fyd_resolve_transition_work_dir' _ "$LIB" 2>/dev/null)"; rc=$?
	expect_refusal "t_resolve_unresolvable_home (relative answer)" "$rc" "$out"
	out="$(env -u TWD_FAKE_ANSWER HOME="${WORK}/keydir" PATH="${STUBS}/empty-user:${PATH}" bash -c '. "$1" && fyd_resolve_transition_work_dir' _ "$LIB" 2>/dev/null)"; rc=$?
	expect_refusal "t_resolve_unresolvable_home (no user name -> HOME fallback)" "$rc" "$out"
}
t_ensure_creates_700() {
	local h out rc
	h="$(new_home ensure-create)"
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	t_assert_eq "t_ensure_creates_700 (stdout)" "${h}/${TAIL}" "$out"
	t_assert_eq "t_ensure_creates_700 (rc)" "0" "$rc"
	t_assert_eq "t_ensure_creates_700 (mode)" "$FYD_TRANSITION_WORK_DIR_MODE" "$(mode_of "${h}/${TAIL}")"
}
t_ensure_accepts_existing_700() {
	local h out rc
	h="$(new_home ensure-ok)"; mkdir -m 700 "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	t_assert_eq "t_ensure_accepts_existing_700" "0:${h}/${TAIL}" "${rc}:${out}"
}
t_ensure_refuses_755() {
	local h out rc
	h="$(new_home ensure-755)"; mkdir "${h}/${TAIL}"; chmod 755 "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_755" "$rc" "$out"
	t_assert_eq "t_ensure_refuses_755 (mode not repaired)" "755" "$(mode_of "${h}/${TAIL}")"
}
t_ensure_refuses_symlink() {
	local h out rc
	h="$(new_home ensure-link)"; mkdir -m 700 "${WORK}/ensure-link/target"; ln -s "${WORK}/ensure-link/target" "${h}/${TAIL}"; chmod -h 700 "${h}/${TAIL}" 2>/dev/null
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_symlink" "$rc" "$out"
	if [ -L "${h}/${TAIL}" ]; then t_pass "t_ensure_refuses_symlink (link kept)"; else t_fail "t_ensure_refuses_symlink (link kept)"; fi
}
t_ensure_refuses_dangling_symlink() {
	local h out rc
	h="$(new_home ensure-dangle)"; ln -s "${WORK}/ensure-dangle/nowhere" "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_dangling_symlink" "$rc" "$out"
	if [ ! -e "${WORK}/ensure-dangle/nowhere" ]; then t_pass "t_ensure_refuses_dangling_symlink (target not created)"; else t_fail "t_ensure_refuses_dangling_symlink (target not created)"; fi
}
t_ensure_refuses_file() {
	local h out rc
	h="$(new_home ensure-file)"; : > "${h}/${TAIL}"; chmod 700 "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_file" "$rc" "$out"
	if [ -f "${h}/${TAIL}" ]; then t_pass "t_ensure_refuses_file (file kept)"; else t_fail "t_ensure_refuses_file (file kept)"; fi
}
t_ensure_refuses_other_uid() {
	local h out rc
	h="$(new_home ensure-uid)"; mkdir -m 700 "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" "${STUBS}/other-uid" fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_other_uid" "$rc" "$out"
}
t_ensure_refuses_stat_unreadable() {
	local h out rc
	h="$(new_home ensure-nostat)"; mkdir -m 700 "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" "${STUBS}/no-stat" fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_stat_unreadable (both)" "$rc" "$out"
	out="$(lib_run "$h" "$h" "${STUBS}/no-stat-mode" fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_stat_unreadable (mode only)" "$rc" "$out"
	out="$(lib_run "$h" "$h" "${STUBS}/no-stat-uid" fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_refuses_stat_unreadable (owner only)" "$rc" "$out"
}
t_ensure_gnu_stat_form() {
	local h out rc real_stat
	real_stat="$(command -v stat)"
	if ! "$real_stat" -f %Lp "$WORK" >/dev/null 2>&1; then t_pass "t_ensure_gnu_stat_form (GNU host: the real stat is the GNU form)"; return; fi
	mkdir -p "${STUBS}/gnu-stat"
	printf '#!/bin/sh\n[ "$1" = "-c" ] || exit 1\ncase "$2" in %%a) exec %s -f %%Lp "$3" ;; %%u) exec %s -f %%u "$3" ;; *) exit 1 ;; esac\n' "$real_stat" "$real_stat" > "${STUBS}/gnu-stat/stat"
	chmod +x "${STUBS}/gnu-stat/stat"
	h="$(new_home ensure-gnustat)"; mkdir -m 700 "${h}/${TAIL}"
	out="$(lib_run "$h" "$h" "${STUBS}/gnu-stat" fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	t_assert_eq "t_ensure_gnu_stat_form" "0:${h}/${TAIL}" "${rc}:${out}"
}
t_ensure_no_parent() {
	local h out rc
	h="${WORK}/ensure-noparent/home"; mkdir -p "$h"
	out="$(lib_run "$h" "$h" - fyd_ensure_transition_work_dir 2>/dev/null)"; rc=$?
	expect_refusal "t_ensure_no_parent" "$rc" "$out"
	if [ ! -e "${h}/${FYD_PROJECT_CONFIG_REL}" ]; then t_pass "t_ensure_no_parent (parent not created)"; else t_fail "t_ensure_no_parent (parent not created)"; fi
}
# put_named <dir> — the 7 named files, mode 600.
put_named() {
	local rel
	for rel in $NAMED_RELS; do : > "$1/${rel##*/}"; chmod 600 "$1/${rel##*/}"; done
}
t_clean_removes_named() {
	local h rc
	h="$(new_home clean-named)"; mkdir -m 700 "${h}/${TAIL}"; put_named "${h}/${TAIL}"
	lib_run "$h" "$h" - fyd_clean_transition_work_dir >/dev/null 2>&1; rc=$?
	t_assert_eq "t_clean_removes_named (rc)" "0" "$rc"
	if [ ! -e "${h}/${TAIL}" ]; then t_pass "t_clean_removes_named (dir gone)"; else t_fail "t_clean_removes_named (dir gone)"; fi
}
t_clean_keeps_unknown() {
	local h rc err
	h="$(new_home clean-unknown)"; mkdir -m 700 "${h}/${TAIL}"; put_named "${h}/${TAIL}"; echo keep > "${h}/${TAIL}/not-ours.txt"
	err="$(lib_run "$h" "$h" - fyd_clean_transition_work_dir 2>&1 >/dev/null)"; rc=$?
	if [ "$rc" -ne 0 ]; then t_pass "t_clean_keeps_unknown (non-zero)"; else t_fail "t_clean_keeps_unknown (non-zero)" "rc=0"; fi
	if [ -f "${h}/${TAIL}/not-ours.txt" ] && [ -d "${h}/${TAIL}" ]; then t_pass "t_clean_keeps_unknown (file and dir stay)"; else t_fail "t_clean_keeps_unknown (file and dir stay)"; fi
	case "$err" in *not-ours.txt*) t_pass "t_clean_keeps_unknown (listed on stderr)" ;; *) t_fail "t_clean_keeps_unknown (listed on stderr)" "[$err]" ;; esac
	if [ ! -e "${h}/${TAIL}/${FYD_BROADCAST_TOKEN_REL##*/}" ]; then t_pass "t_clean_keeps_unknown (named ones removed)"; else t_fail "t_clean_keeps_unknown (named ones removed)"; fi
}
t_clean_absent_ok() {
	local h rc
	h="$(new_home clean-absent)"
	lib_run "$h" "$h" - fyd_clean_transition_work_dir >/dev/null 2>&1; rc=$?
	t_assert_eq "t_clean_absent_ok" "0" "$rc"
}
t_clean_refuses_755() {
	local h rc
	h="$(new_home clean-755)"; mkdir "${h}/${TAIL}"; put_named "${h}/${TAIL}"; chmod 755 "${h}/${TAIL}"
	lib_run "$h" "$h" - fyd_clean_transition_work_dir >/dev/null 2>&1; rc=$?
	if [ "$rc" -ne 0 ]; then t_pass "t_clean_refuses_755 (non-zero)"; else t_fail "t_clean_refuses_755 (non-zero)" "rc=0"; fi
	if [ -e "${h}/${TAIL}/${FYD_BROADCAST_TOKEN_REL##*/}" ]; then t_pass "t_clean_refuses_755 (contents stay)"; else t_fail "t_clean_refuses_755 (contents stay)"; fi
}
t_clean_refuses_symlink() {
	local h rc
	h="$(new_home clean-link)"; mkdir -m 700 "${WORK}/clean-link/target"; put_named "${WORK}/clean-link/target"
	ln -s "${WORK}/clean-link/target" "${h}/${TAIL}"; chmod -h 700 "${h}/${TAIL}" 2>/dev/null
	lib_run "$h" "$h" - fyd_clean_transition_work_dir >/dev/null 2>&1; rc=$?
	if [ "$rc" -ne 0 ]; then t_pass "t_clean_refuses_symlink (non-zero)"; else t_fail "t_clean_refuses_symlink (non-zero)" "rc=0"; fi
	if [ -e "${WORK}/clean-link/target/${FYD_BROADCAST_TOKEN_REL##*/}" ]; then t_pass "t_clean_refuses_symlink (target contents stay)"; else t_fail "t_clean_refuses_symlink (target contents stay)"; fi
}
t_cli_usage() {
	local rc
	bash "$CLI" >/dev/null 2>&1; rc=$?;            t_assert_eq "t_cli_usage (no argument)" "2" "$rc"
	bash "$CLI" x >/dev/null 2>&1; rc=$?;          t_assert_eq "t_cli_usage (unknown word)" "2" "$rc"
	bash "$CLI" ensure extra >/dev/null 2>&1; rc=$?; t_assert_eq "t_cli_usage (extra argument)" "2" "$rc"
	bash "$CLI" clean extra >/dev/null 2>&1; rc=$?;  t_assert_eq "t_cli_usage (clean extra)" "2" "$rc"
}
t_cli_ensure_clean() {
	# The real login home is never written: `id` names a user that does not exist,
	# so the home is unresolvable and both words must exit 1 with no stdout.
	local out rc
	out="$(PATH="${STUBS}/no-user:${PATH}" bash "$CLI" ensure 2>/dev/null)"; rc=$?
	t_assert_eq "t_cli_ensure_clean (ensure, unresolvable home)" "1:" "${rc}:${out}"
	out="$(PATH="${STUBS}/no-user:${PATH}" bash "$CLI" clean 2>/dev/null)"; rc=$?
	t_assert_eq "t_cli_ensure_clean (clean, unresolvable home)" "1:" "${rc}:${out}"
	# The header carries the two marks the premerge gate reads.
	if head -n 12 "$CLI" | grep -qF '# PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).' && head -n 12 "$CLI" | grep -qF 'CHAIN: none — LOCAL FILES ONLY'; then
		t_pass "t_cli_ensure_clean (header marks)"
	else
		t_fail "t_cli_ensure_clean (header marks)"
	fi
}
t_no_rm_rf() {
	local hits
	hits="$(grep -nE 'rm[[:space:]]+(-[A-Za-z]*[rR][A-Za-z]*|--recursive)|-delete|rm[[:space:]]+-r' "$LIB" "$CLI" 2>/dev/null)"
	if [ -z "$hits" ]; then t_pass "t_no_rm_rf"; else t_fail "t_no_rm_rf" "$hits"; fi
}

t_resolve_from_keystore_home
t_resolve_uses_login_home_fn
t_resolve_no_side_effect
t_resolve_unresolvable_home
t_ensure_creates_700
t_ensure_accepts_existing_700
t_ensure_refuses_755
t_ensure_refuses_symlink
t_ensure_refuses_dangling_symlink
t_ensure_refuses_file
t_ensure_refuses_other_uid
t_ensure_refuses_stat_unreadable
t_ensure_gnu_stat_form
t_ensure_no_parent
t_clean_removes_named
t_clean_keeps_unknown
t_clean_absent_ok
t_clean_refuses_755
t_clean_refuses_symlink
t_cli_usage
t_cli_ensure_clean
t_no_rm_rf

t_summary transition-work-dir
