#!/usr/bin/env bash
# scripts/lib/transition-work-dir.sh — the transition's one work dir under the
# project config dir of the LOGIN home (sourced, not executed).
#
# CHAIN: none — LOCAL FILES ONLY. It never runs proton, never calls a network
#        tool, never signs; it makes, checks and empties one local directory.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).
#
# The dir holds the broadcast token, the dry-run records, the signed fragment
# and the working copies of one cycle transition, so it is private: a dir that
# is not ours, not a plain dir, or not mode 700 is never used and never
# repaired (the caller stops). The names come from scripts/lib/operator-paths.sh
# (FYD_TRANSITION_WORK_DIR_REL and the seven FYD_*_REL files in it); the login
# home comes from fyd_login_home in scripts/lib/require-keystore-home.sh, because
# a transition script runs with HOME = a keystore dir and $HOME is NOT the login
# home there.
#
# Functions (each returns 0 on success; every refusal is non-zero, prints
# nothing on stdout and one reason line on stderr):
#   fyd_resolve_transition_work_dir  absolute path on stdout; no side effect
#   fyd_ensure_transition_work_dir   make the dir (700) if absent, then print its path
#                                    only if it is a non-symlink dir of ours with mode 700
#   fyd_clean_transition_work_dir    remove the seven named files, then the dir if it is
#                                    then empty; an unknown file stays and is listed
#
# Does not assume `set -e`. Must stay bash 3.2 compatible (macOS /bin/bash).

# ---- definitions ------------------------------------------------------------
# shellcheck source=scripts/lib/require-keystore-home.sh
. "$(dirname "${BASH_SOURCE[0]}")/require-keystore-home.sh"
# The files clean may remove: only these names, in the work dir.
FTW_NAMED_FILE_RELS=(
	"${FYD_BROADCAST_TOKEN_REL:-}"
	"${FYD_7A_PREVIEW_REL:-}"
	"${FYD_MAINNET_DRYRUN_LOG_REL:-}"
	"${FYD_MAINNET_SIGN_OUTPUT_REL:-}"
	"${FYD_ANCHOR_HISTORY_COPY_REL:-}"
	"${FYD_CYCLE_HISTORY_COPY_REL:-}"
	"${FYD_INCIDENTS_NEXT_REL:-}"
)

# ---- internals ----------------------------------------------------------------
# ftw__stat_mode / ftw__stat_uid <path> — GNU form first, then BSD (as bin/safe-broadcast).
ftw__stat_mode() {
	if stat -c %a "$1" 2>/dev/null; then :; elif stat -f %Lp "$1" 2>/dev/null; then :; else return 1; fi
}
ftw__stat_uid() {
	if stat -c %u "$1" 2>/dev/null; then :; elif stat -f %u "$1" 2>/dev/null; then :; else return 1; fi
}
# ftw__refuse <reason> — one line on stderr, return 1.
ftw__refuse() {
	echo "transition work dir: $1" >&2
	return 1
}
# ftw__dir_is_ours <dir> — 0 only if every condition is positively seen:
# not a symlink, a dir, our uid, mode exactly FYD_TRANSITION_WORK_DIR_MODE.
ftw__dir_is_ours() {
	local dir="$1" mode owner me
	[ ! -L "$dir" ] || ftw__refuse "$dir is a symlink" || return 1
	[ -d "$dir" ] || ftw__refuse "$dir is not a directory" || return 1
	me="$(id -u 2>/dev/null)"
	case "$me" in ''|*[!0-9]*) ftw__refuse "cannot read my uid" || return 1 ;; esac
	owner="$(ftw__stat_uid "$dir")"
	case "$owner" in ''|*[!0-9]*) ftw__refuse "cannot read the owner of $dir" || return 1 ;; esac
	[ "$owner" = "$me" ] || ftw__refuse "$dir is not owned by me" || return 1
	mode="$(ftw__stat_mode "$dir")"
	case "$mode" in ''|*[!0-7]*) ftw__refuse "cannot read the mode of $dir" || return 1 ;; esac
	[ "$mode" = "${FYD_TRANSITION_WORK_DIR_MODE:-}" ] || ftw__refuse "$dir has mode $mode, not ${FYD_TRANSITION_WORK_DIR_MODE:-?}" || return 1
	return 0
}

# ---- public ---------------------------------------------------------------------
fyd_resolve_transition_work_dir() {
	local login_home
	if [ "${FYD_OPERATOR_PATHS_LOADED:-0}" != "1" ] || [ -z "${FYD_TRANSITION_WORK_DIR_REL:-}" ] || [ -z "${FYD_TRANSITION_WORK_DIR_MODE:-}" ]; then
		ftw__refuse "the names in scripts/lib/operator-paths.sh could not be read"
		return 1
	fi
	# An empty `id -un` makes the tilde lookup fall back to $HOME (a keystore dir): refuse.
	[ -n "$(id -un 2>/dev/null)" ] || { ftw__refuse "cannot resolve the login user"; return 1; }
	login_home="$(fyd_login_home)"
	case "$login_home" in
		/?*) ;;
		*) ftw__refuse "cannot resolve the login home"; return 1 ;;
	esac
	printf '%s/%s\n' "$login_home" "$FYD_TRANSITION_WORK_DIR_REL"
}

fyd_ensure_transition_work_dir() {
	local dir parent
	dir="$(fyd_resolve_transition_work_dir)" || return 1
	if [ ! -e "$dir" ] && [ ! -L "$dir" ]; then
		parent="$(dirname "$dir")"
		[ -d "$parent" ] || { ftw__refuse "$parent does not exist (it is not created here)"; return 1; }
		( umask 077 && mkdir -m "$FYD_TRANSITION_WORK_DIR_MODE" "$dir" ) 2>/dev/null \
			|| { ftw__refuse "cannot create $dir"; return 1; }
	fi
	ftw__dir_is_ours "$dir" || return 1
	printf '%s\n' "$dir"
}

fyd_clean_transition_work_dir() {
	local dir rel name
	dir="$(fyd_resolve_transition_work_dir)" || return 1
	if [ ! -e "$dir" ] && [ ! -L "$dir" ]; then
		return 0
	fi
	ftw__dir_is_ours "$dir" || return 1
	for rel in "${FTW_NAMED_FILE_RELS[@]}"; do
		[ -n "$rel" ] || { ftw__refuse "a file name in operator-paths.sh is empty; nothing removed"; return 1; }
	done
	for rel in "${FTW_NAMED_FILE_RELS[@]}"; do
		name="${rel##*/}"
		rm -f -- "${dir}/${name}" 2>/dev/null
	done
	if ! rmdir "$dir" 2>/dev/null; then
		echo "transition work dir: $dir still holds files that are not on the list; nothing else removed:" >&2
		ls -A "$dir" >&2
		return 1
	fi
	return 0
}

# shellcheck disable=SC2034
FTW_LOADED=1
