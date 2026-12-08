#!/usr/bin/env bash
# test-tmpdir-guard-repo.sh — gate: no tracked test makes a temp dir with a bare
# `mktemp -d`, removes one with `trap '... rm -rf ...'`, or removes a variable made
# by tg_make_tmpdir with a bare `rm -rf "$VAR"`, outside the guard
# (tests/lib/tmpdir-guard.sh). Looks at tracked files only (git grep); writes nothing.
#
# CHAIN: none. No network, no proton, no key.
#        PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).
#
# Usage: bash tests/tmpdir-guard/test-tmpdir-guard-repo.sh   (rc 0 = gate holds)

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
cd "$REPO_ROOT" || exit 1

# --- definitions -------------------------------------------------------------
GUARD_FILE="tests/lib/tmpdir-guard.sh"
SELF_FILE="tests/tmpdir-guard/test-tmpdir-guard-repo.sh"
PATTERN_MAKE='mktemp +-d'
PATTERN_REMOVE='trap .*rm -rf'
PATTERN_GUARDED_ASSIGN='[A-Za-z_][A-Za-z_0-9]*="\$\(tg_make_tmpdir'
# bare whole-dir removal of VAR as ANY argument of one rm -rf command (up to ; & | or ')'):
# "$VAR" / "${VAR}" / "${VAR:?}" are counted; "$VAR/sub" and "$VAR.bk" are not
PATTERN_BARE_REMOVE_OF_GUARDED_VAR_TEMPLATE='rm -rf( [^;&|)]*)? "?\$\{?@VAR@(:\?)?\}?"?( |;|$|\))'
# Exceptions: "<file>|<fixed text that must appear in the hit line>". These are
# data (strings that rewrite a script under test), not temp dirs of this suite.
# Matched by file and content, never by line number. An entry that matches no
# hit is stale and fails the gate. "=<text>": exact whole-line match (the line
# must equal <text>); any other text only has to appear in the line.
EXCEPTIONS=(
	'tests/backup-host-config/test-backup-host-config.sh|trap \x27rm -rf "\$SIDE"\x27'
	# fixed ".tmp-*" places under the test's own dir, not mktemp dirs
	'tests/site-compare/test-compare-public.sh|rm -rf "$TMP"'
	'tests/site-data/test-site-data.sh|rm -rf "$work"'
	'tests/site-hash/test-no-unhashed-imports-self.sh|rm -rf "$RUN"'
	'tests/site-js/test-site-js-masked-sync.sh|rm -rf "$WORK_DIR"'
	'tests/site-palette/test-site-tokens.sh|rm -rf "$TMP"'
	'tests/install-notify-route/mutants-touched-scripts.sh|mktemp -d -t'
	# a heredoc fixture: lines fed to the template-less mktemp counter as data, not temp dirs of this suite
	'tests/mktemp-template/test-mktemp-template.sh|=a=$(mktemp -d)'
	'tests/mktemp-template/test-mktemp-template.sh|=a=$(mktemp -d -t bad13.XXXXXX)'
	'tests/mktemp-template/test-mktemp-template.sh|=a=$(mktemp -dt bad14.XXXXXX)'
	'tests/mktemp-template/test-mktemp-template.sh|=a=$(mktemp -d "${TMPDIR:-/tmp}/ok2.XXXXXX")'
	'tests/mktemp-template/test-mktemp-template.sh|=a=$(mktemp -d "${TMPDIR:-/tmp}/ok7.XXXXXX") || die "mktemp failed"'
	'tests/mktemp-template/test-mktemp-template.sh|=a=$(mktemp -d "${TMPDIR:-/tmp}/ok-t.XXXXXX")'
	# an old site's HTML copied as data (a shell command shown on a page), not test code
	'tests/site-content/fixtures/old-07f413e/ja/verify/index.html|<code>TMP=$(mktemp -d)'
	'tests/site-content/fixtures/old-07f413e/verify/index.html|<code>TMP=$(mktemp -d)'
)

# --- scan --------------------------------------------------------------------
ex_used=()
for _ in "${EXCEPTIONS[@]}"; do ex_used+=(0); done
violations=0
checked=0

exception_word_matches() { # <line content> <ex_word>: "=<text>" must equal the whole line, else a fixed-text hit
	case "$2" in
		=*) [ "$1" = "${2#=}" ] ;;
		*) printf '%s' "$1" | grep -Fq -- "$2" ;;
	esac
}

scan() { # <label> <pattern>
	local label="$1" pattern="$2" line file rest content i ex ex_file ex_word hit
	while IFS= read -r line; do
		file="${line%%:*}"; rest="${line#*:}"; content="${rest#*:}"
		case "$file" in "$GUARD_FILE"|"$SELF_FILE") continue ;; esac
		# comment-only line (leading blanks then #) is not code
		if printf '%s' "$content" | grep -Eq '^[[:space:]]*#'; then continue; fi
		checked=$((checked+1))
		hit=0
		i=0
		for ex in "${EXCEPTIONS[@]}"; do
			ex_file="${ex%%|*}"; ex_word="${ex#*|}"
			if [ "$file" = "$ex_file" ] && exception_word_matches "$content" "$ex_word"; then
				ex_used[$i]=1; hit=1
			fi
			i=$((i+1))
		done
		if [ "$hit" -eq 0 ]; then
			echo "FAIL: [$label] outside the guard: $line"
			violations=$((violations+1))
		fi
	done < <(git grep -nE "$pattern" -- tests)
}

scan make "$PATTERN_MAKE"
scan remove "$PATTERN_REMOVE"

# A variable made by tg_make_tmpdir must be removed by tg_remove_tmpdir only.
# Fail closed: a git grep that cannot run is a violation, never a pass.
scan_bare_remove_of_guarded_vars() {
	local assigns rc line file rest var pat hits found
	assigns="$(git grep -nE "$PATTERN_GUARDED_ASSIGN" -- tests)"; rc=$?
	if [ "$rc" -gt 1 ]; then
		echo "FAIL: [bare-remove] git grep failed (rc $rc); cannot count"
		violations=$((violations+1)); return
	fi
	found="$(
		while IFS= read -r line; do
			file="${line%%:*}"; rest="${line#*:}"; rest="${rest#*:}"
			var="$(printf '%s' "$rest" | grep -oE "$PATTERN_GUARDED_ASSIGN" | head -1 | cut -d= -f1)"
			[ -n "$var" ] || continue
			pat="${PATTERN_BARE_REMOVE_OF_GUARDED_VAR_TEMPLATE//@VAR@/$var}"
			hits="$(grep -nE "$pat" "$file" | grep -Ev '^[0-9]+:[[:space:]]*#')" || true
			[ -z "$hits" ] || printf '%s\n' "$hits" | sed "s|^|$file [$var] |"
		done <<< "$assigns" | sort -u
	)"
	[ -n "$found" ] || return 0
	while IFS= read -r line; do
		echo "FAIL: [bare-remove] $line (use tg_remove_tmpdir)"
		violations=$((violations+1))
	done <<< "$found"
}
scan_bare_remove_of_guarded_vars

stale=0
i=0
for ex in "${EXCEPTIONS[@]}"; do
	if [ "${ex_used[$i]}" -eq 0 ]; then
		echo "FAIL: stale exception (matches no line): $ex"
		stale=$((stale+1))
	fi
	i=$((i+1))
done

echo "code lines checked: $checked  violations: $violations  stale exceptions: $stale"
if [ "$violations" -eq 0 ] && [ "$stale" -eq 0 ]; then
	echo "PASS: no test makes or removes a temp dir outside the guard"
	exit 0
fi
exit 1
