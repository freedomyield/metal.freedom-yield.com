#!/usr/bin/env bash
# tests/lib/tmpdir-guard.sh — the one guard that makes and removes the temp dirs
# of test suites. Sourced; never exits the caller; does not rely on `set -e`.
#
# Why it exists: `T="$(mktemp -d -t x.XXXXXX)"` fails inside the macOS sandbox
# (`-t` ignores $TMPDIR), T became empty, `cd "$T" && pwd -P` became the current
# directory, and the suite's `trap 'rm -rf "$T"' EXIT` deleted the worktree it
# was started from (2026-12-07, twice). Make never uses `-t` and never returns
# an empty path; remove refuses anything that is not plainly a dir this guard made.
#
#   tg_make_tmpdir <label> [<parent>]
#       label: [A-Za-z0-9._-]+ (else rc 1). parent: default ${TMPDIR:-$TG_DEFAULT_PARENT_FALLBACK}.
#       Makes <parent>/<label>.XXXXXX with `mktemp -d`. Success: its physical
#       absolute path on stdout (one line), rc 0. Failure: nothing on stdout,
#       one reason line on stderr, rc 1.
#   tg_remove_tmpdir <path>
#       `rm -rf` only when ALL hold: non-empty; absolute; not the root; a real dir
#       (not a symlink); basename is <label>.<6+ letters/digits>; not the HOME this
#       guard was loaded under, nor above it; not the current directory's git
#       top-level, nor above it, nor inside it. A path that is already gone: rc 0.
#       Otherwise nothing is removed, one reason line on stderr, rc 1.
#
# The caller's form (every suite):
#   . "<repo root>/tests/lib/tmpdir-guard.sh"
#   T="$(tg_make_tmpdir <name>)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
#   trap 'tg_remove_tmpdir "$T"' EXIT
#
# HOME is read ONCE, when this file is sourced. Suites point HOME at a throwaway
# dir inside their temp dir later; their cleanup must still work, and the real
# HOME is what has to be protected. Source this file BEFORE changing HOME.
# A temp dir inside the current git repo is refused at removal: run the suites
# with TMPDIR outside the repo.

TG_DEFAULT_PARENT_FALLBACK=/tmp

TG_HOME_AT_LOAD=""
if [ -n "${HOME:-}" ] && [ -d "$HOME" ]; then
	TG_HOME_AT_LOAD="$(cd "$HOME" 2>/dev/null && pwd -P)" || TG_HOME_AT_LOAD=""
fi

tg_make_tmpdir() {
	local label="${1-}" parent="${2-}" made phys
	case "$label" in
		''|*[!A-Za-z0-9._-]*) echo "tg_make_tmpdir: bad label [$label]" >&2; return 1 ;;
	esac
	if [ -z "$parent" ]; then parent="${TMPDIR:-$TG_DEFAULT_PARENT_FALLBACK}"; fi
	made="$(mktemp -d "${parent%/}/${label}.XXXXXX" 2>/dev/null)" || made=""
	if [ -z "$made" ] || [ ! -d "$made" ]; then
		echo "tg_make_tmpdir: could not make a temp dir under [$parent]" >&2
		return 1
	fi
	phys="$(cd "$made" 2>/dev/null && pwd -P)" || phys=""
	if [ -z "$phys" ]; then
		echo "tg_make_tmpdir: could not resolve [$made]" >&2
		return 1
	fi
	printf '%s\n' "$phys"
}

tg_remove_tmpdir() {
	local path="${1-}" phys base suffix label top
	if [ -z "$path" ]; then echo "tg_remove_tmpdir: refused — empty path" >&2; return 1; fi
	case "$path" in
		/*) ;;
		*) echo "tg_remove_tmpdir: refused — not an absolute path [$path]" >&2; return 1 ;;
	esac
	if [ -L "$path" ]; then echo "tg_remove_tmpdir: refused — a symlink [$path]" >&2; return 1; fi
	if [ ! -e "$path" ]; then return 0; fi
	if [ ! -d "$path" ]; then echo "tg_remove_tmpdir: refused — not a dir [$path]" >&2; return 1; fi

	base="${path##*/}"
	suffix="${base##*.}"
	label="${base%.*}"
	if [ "$base" = "$suffix" ] || [ -z "$label" ] || [ "${#suffix}" -lt 6 ]; then
		echo "tg_remove_tmpdir: refused — not shaped <label>.XXXXXX [$base]" >&2; return 1
	fi
	case "$label" in *[!A-Za-z0-9._-]*) echo "tg_remove_tmpdir: refused — bad label [$base]" >&2; return 1 ;; esac
	case "$suffix" in *[!A-Za-z0-9]*) echo "tg_remove_tmpdir: refused — bad suffix [$base]" >&2; return 1 ;; esac

	phys="$(cd "$path" 2>/dev/null && pwd -P)" || phys=""
	if [ -z "$phys" ]; then echo "tg_remove_tmpdir: refused — cannot resolve [$path]" >&2; return 1; fi
	case "$phys" in
		*[!/]*) ;;
		*) echo "tg_remove_tmpdir: refused — the root [$phys]" >&2; return 1 ;;
	esac

	if [ -z "$TG_HOME_AT_LOAD" ]; then echo "tg_remove_tmpdir: refused — HOME was unknown when loaded" >&2; return 1; fi
	case "$TG_HOME_AT_LOAD/" in
		"$phys"/*) echo "tg_remove_tmpdir: refused — HOME or above it [$phys]" >&2; return 1 ;;
	esac

	top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
	if [ -n "$top" ]; then
		top="$(cd "$top" 2>/dev/null && pwd -P)" || top=""
		if [ -z "$top" ]; then echo "tg_remove_tmpdir: refused — cannot resolve the repo root" >&2; return 1; fi
		case "$phys/" in
			"$top"/*) echo "tg_remove_tmpdir: refused — the repo root or inside it [$phys]" >&2; return 1 ;;
		esac
		case "$top/" in
			"$phys"/*) echo "tg_remove_tmpdir: refused — above the repo root [$phys]" >&2; return 1 ;;
		esac
	fi

	rm -rf -- "$phys" || { echo "tg_remove_tmpdir: rm failed [$phys]" >&2; return 1; }
	return 0
}

TG_LOADED=1
