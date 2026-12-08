#!/usr/bin/env bash
# test-mktemp-template.sh — a bare `mktemp` / `mktemp -d` ignores TMPDIR on macOS, so
# a gate run inside safe-run (TMPDIR pointed at a throwaway dir) cannot write there
# (2026-12-07 S7-W3). Every `$(mktemp ...)` in scripts/ and bin/ must name a template:
#     mktemp "${TMPDIR:-/tmp}/<name>.XXXXXX"      mktemp -d "${TMPDIR:-/tmp}/<name>.XXXXXX"
#
# What is counted: a shell call `$(mktemp ...)` or `mktemp ...` between backticks whose
# own arguments hold neither a template (three X in a row) nor a TMPDIR-based path, or
# that carry a `-t` flag word.
# The judgement is fail-closed (CLAUDE.md 5.3): every form not known to be safe
# (`-q`, `-u`, `--tmpdir`, a variable path ...) is counted as template-less.
# `-p <dir> <template>` calls name a place themselves and are not counted.
# A `-t` call (`-t`, `-d -t`, `-dt` ...) is counted even when it holds a template: macOS
# `mktemp -t` also ignores TMPDIR (2026-12-08 E6), so it is the same finding.
#
# CHAIN: none — reads files only (the throwaway fixture lives under TMPDIR).
#
# Usage:
#   bash tests/mktemp-template/test-mktemp-template.sh

set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/assert.sh
. "${REPO_ROOT}/tests/lib/assert.sh"
# shellcheck source=../lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"

SCAN_DIRS=(scripts bin)

# EXCLUDED: files that still hold a template-less call and are fixed by another lane.
# One row per file: "<path relative to the repo root>|<reason>".
EXCLUDED=(
	"scripts/check-account-name-scope.sh|other lane (supervisor D, branch file list of 2026-12-08)"
	"scripts/append-anchor-history.sh|cycle-transition script (supervisor D)"
	"scripts/gen-anchor-receipt.sh|cycle-transition script (supervisor D)"
	"scripts/gen-anchor-source.sh|cycle-transition script (supervisor D)"
	"scripts/uptime-history.sh|cycle-transition script (supervisor D)"
	"scripts/operator-local/commit-anchor-source.sh|cycle-transition script (supervisor D)"
	"scripts/lib/identity-pq.sh|identity tool (supervisor M)"
	"scripts/operator-local/gen-identity.sh|identity tool (supervisor M)"
	"scripts/install-metal-identity-pins-cron.sh|identity tool (supervisor M, name holds 'identity')"
	"bin/safe-broadcast|mktemp -t call; broadcast guard (supervisor D)"
	"scripts/install-rehearsal-preflight.sh|mktemp -t call; rehearsal script (supervisor D)"
	"scripts/operator-local/test-commit-anchor-source.sh|mktemp -t call; cycle-transition script (supervisor D)"
	"scripts/preview-cycle-anchor-broadcast.sh|mktemp -t call; cycle-transition script (supervisor D)"
	"scripts/resume-after-cycle-start.sh|mktemp -t call; cycle-transition script (supervisor D)"
	"scripts/run-anchor-pipeline.sh|mktemp -t call; cycle-transition script (supervisor D)"
	"scripts/run-testnet-rehearsal.sh|mktemp -t call; rehearsal script (supervisor D)"
	"scripts/sign-anchor-event.sh|mktemp -t call; cycle-transition script (supervisor D)"
	"scripts/lib/publish-scan.sh|mktemp -t call; publish-guard (supervisor G)"
	"scripts/install-tier1-hook.sh|mktemp -t call; push gate hook installer (supervisor G)"
)

# count_templateless_mktemp FILE...  prints "file:line: <line>" once per template-less call.
count_templateless_mktemp() {
	awk '
	function scan(rest, file, lineno, whole,   start, closer, argstart, depth, i, c, args) {
		while (match(rest, /(\$\(|`)[^)`]*mktemp/)) {
			start = RSTART
			closer = (substr(rest, start, 1) == "`") ? "`" : ")"
			argstart = RSTART + RLENGTH
			depth = 0
			args = ""
			for (i = argstart; i <= length(rest); i++) {
				c = substr(rest, i, 1)
				if (c == "(") depth++
				else if (c == ")") { if (closer == ")" && depth == 0) break; depth-- }
				else if (c == "`" && closer == "`") break
				args = args c
			}
			# A `-t` flag word (alone or inside a flag cluster) is counted whatever else the
			# arguments hold: BSD/macOS `-t` builds its path from the OS, not from TMPDIR.
			if (args !~ /XXX|TMPDIR/ || args ~ /(^|[ \t])-[a-zA-Z]*t[a-zA-Z]*([ \t]|$)/) print file ":" lineno ": " whole  # JUDGE
			rest = substr(rest, i + 1)
		}
	}
	/^[ \t]*#/ { next }
	{ scan($0, FILENAME, FNR, $0) }
	' "$@"
}

is_excluded() {
	local row
	for row in "${EXCLUDED[@]}"; do
		[ "${row%%|*}" = "$1" ] && return 0
	done
	return 1
}

WORK="$(tg_make_tmpdir mktemp-template-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$WORK"' EXIT

# --- M2: the counter itself, on a made-up script ---------------------------------
# Lines marked BAD must each be counted once; lines marked OK must not be counted.
cat >"$WORK/fixture.sh" <<'EOF'
a=$(mktemp)
a=$(mktemp -d)
a=$(mktemp -q)
a=$(mktemp -u)
a=$(mktemp --tmpdir)
a=`mktemp`
a="$(umask 077; mktemp)"
a="$(mktemp -p "$(dirname "$h")")"
a=$(mktemp); b=$(mktemp "${TMPDIR:-/tmp}/x.XXXXXX")
b=$(mktemp "${TMPDIR:-/tmp}/x.XXXXXX"); a=$(mktemp)
a="$(mktemp "$somewhere")"
a=$(mktemp -t bad12.XXXXXX)
a=$(mktemp -d -t bad13.XXXXXX)
a=$(mktemp -dt bad14.XXXXXX)
a=`mktemp -t bad15.XXXXXX`
a="$(mktemp -t "${TMPDIR:-/tmp}/bad16.XXXXXX")"
a=$(mktemp "${TMPDIR:-/tmp}/ok1.XXXXXX")
a=$(mktemp -d "${TMPDIR:-/tmp}/ok2.XXXXXX")
a="$(mktemp -p "$(dirname "$h")" .ok3.XXXXXX)"
a="$(umask 077; mktemp "${d}/.ok4.XXXXXX")"
a=`mktemp "${TMPDIR:-/tmp}/ok6.XXXXXX"`
a="$(mktemp "${TMPDIR:-/tmp}/${NAME_HOLDING_TEMPLATE}")"
# a=$(mktemp)  commented out, not counted
    # a=$(mktemp -d)  indented comment, not counted
a=$(mktemp -d "${TMPDIR:-/tmp}/ok7.XXXXXX") || die "mktemp failed"
a=$(mktemp -d "${TMPDIR:-/tmp}/ok-t.XXXXXX")
a="$(mktemp -p "$(dirname "$h")" .ok-t8.XXXXXX)"
a=$(foo) || die "mktemp failed"
EOF
want_bad=16
got_bad="$(count_templateless_mktemp "$WORK/fixture.sh" | wc -l | tr -d ' ')"
t_assert_eq "M2 fixture: template-less calls counted (unknown forms count as template-less)" "$want_bad" "$got_bad"
got_lines="$(count_templateless_mktemp "$WORK/fixture.sh" | sed -E 's/^[^:]+:([0-9]+):.*/\1/' | tr '\n' ' ')"
t_assert_eq "M2 fixture: the counted lines are exactly the BAD ones" "1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 " "$got_lines"

# --- M3: the exclusion table holds no stale row ----------------------------------
stale=0
for row in "${EXCLUDED[@]}"; do
	path="${row%%|*}"
	case "$path" in
		scripts/* | bin/*) ;;
		*) stale=$((stale + 1)); echo "  row outside scripts/ bin/: $path" >&2 ;;
	esac
	[ -f "${REPO_ROOT}/${path}" ] || { stale=$((stale + 1)); echo "  row without a file: $path" >&2; }
done
t_assert_eq "M3 exclusion table: every row names an existing file under scripts/ or bin/" "0" "$stale"

# --- M1: no template-less call outside the exclusion table -----------------------
found=0
report="$WORK/found.txt"
: >"$report"
while IFS= read -r f; do
	rel="${f#"${REPO_ROOT}"/}"
	is_excluded "$rel" && continue
	count_templateless_mktemp "$f" | sed "s#^${REPO_ROOT}/##" >>"$report"
done < <(find "${SCAN_DIRS[@]/#/${REPO_ROOT}/}" -type f | sort)
found="$(wc -l <"$report" | tr -d ' ')"
t_assert_eq "M1 scripts/ bin/: template-less mktemp calls outside the exclusion table" "0" "$found"
[ "$found" = 0 ] || sed 's/^/  /' "$report" >&2

printf 'excluded files: %d\n' "${#EXCLUDED[@]}"
t_summary mktemp-template
