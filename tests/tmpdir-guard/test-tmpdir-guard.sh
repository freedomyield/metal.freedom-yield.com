#!/usr/bin/env bash
# test-tmpdir-guard.sh — tests for tests/lib/tmpdir-guard.sh: the one guard that
# makes and removes the temp dirs of test suites.
#
# CHAIN: none. No network, no proton, no key. Everything happens in temp dirs
#        this suite makes itself with the guard; "mktemp fails" is a fake
#        `mktemp` first on PATH, and a "repo" is a throwaway `git init` tree.
#        PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).
#
# Usage: bash tests/tmpdir-guard/test-tmpdir-guard.sh   (rc 0 = all PASS)

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
LIB="$REPO_ROOT/tests/lib/tmpdir-guard.sh"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"

if [ ! -f "$LIB" ]; then
	echo "FATAL: $LIB does not exist" >&2
	exit 1
fi
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$LIB"

REAL_MKTEMP="$(command -v mktemp)"
T="$(tg_make_tmpdir tgtest)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

# A fresh scratch dir inside $T for one case (the case's own area).
case_dir() { mkdir -p "$T/$1" && printf '%s' "$T/$1"; }

# fake_mktemp <dir> <mode>: a `mktemp` first on PATH when <dir> is prepended.
#   fail   — exits 1, prints nothing
#   empty  — exits 0, prints nothing
#   record — logs its argv (one per line, to <dir>/argv.log) and runs the real one
fake_mktemp() {
	mkdir -p "$1"
	cat > "$1/mktemp" <<STUB
#!/usr/bin/env bash
case "$2" in
	fail) exit 1 ;;
	empty) exit 0 ;;
	record) for a in "\$@"; do printf '%s\n' "\$a" >> "$1/argv.log"; done; exec "$REAL_MKTEMP" "\$@" ;;
esac
STUB
	chmod +x "$1/mktemp"
}

# --- make ---------------------------------------------------------------

t_make_ok() {
	local d out rc phys
	d="$(case_dir make_ok)"
	mkdir -p "$d/real"; ln -s "$d/real" "$d/link"
	out="$(tg_make_tmpdir okcase "$d/link" 2>/dev/null)"; rc=$?
	phys="$(cd "$d/real" && pwd -P)"
	if [ "$rc" -eq 0 ] && [ -d "$out" ] && [ "$(cd "$out" && pwd -P)" = "$out" ] \
		&& [ "$(dirname "$out")" = "$phys" ] && [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = "1" ] \
		&& case "${out##*/}" in okcase.??????) true ;; *) false ;; esac; then
		t_pass "t_make_ok"
	else
		t_fail "t_make_ok" "rc=$rc out=$out phys=$phys"
	fi
}

t_make_bad_label() {
	local d bad rc out all=1
	d="$(case_dir make_bad_label)"
	for bad in "" "a b" "a/b" "a*" '$x' "../x" 'a"b'; do
		out="$(tg_make_tmpdir "$bad" "$d" 2>/dev/null)"; rc=$?
		[ "$rc" -eq 1 ] && [ -z "$out" ] || { all=0; echo "  bad label accepted: [$bad] rc=$rc out=$out" >&2; }
	done
	out="$(tg_make_tmpdir 2>/dev/null)"; rc=$?
	[ "$rc" -eq 1 ] && [ -z "$out" ] || all=0
	[ -z "$(ls -A "$d")" ] || all=0
	if [ "$all" -eq 1 ]; then t_pass "t_make_bad_label"; else t_fail "t_make_bad_label"; fi
}

t_make_fails_returns_empty() {
	local d out rc err
	d="$(case_dir make_fails)"
	fake_mktemp "$d/bin" fail
	out="$(cd "$d" && PATH="$d/bin:$PATH" tg_make_tmpdir failcase "$d" 2>"$d/err")"; rc=$?
	err="$(cat "$d/err")"
	if [ "$rc" -eq 1 ] && [ -z "$out" ] && [ -n "$err" ] && [ "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" = "1" ]; then
		t_pass "t_make_fails_returns_empty (mktemp fails)"
	else
		t_fail "t_make_fails_returns_empty (mktemp fails)" "rc=$rc out=[$out] err=[$err]"
	fi
	# mktemp succeeding with no output must not become "the current directory"
	fake_mktemp "$d/bin2" empty
	out="$(cd "$d" && PATH="$d/bin2:$PATH" tg_make_tmpdir failcase "$d" 2>/dev/null)"; rc=$?
	if [ "$rc" -eq 1 ] && [ -z "$out" ]; then
		t_pass "t_make_fails_returns_empty (mktemp prints nothing)"
	else
		t_fail "t_make_fails_returns_empty (mktemp prints nothing)" "rc=$rc out=[$out]"
	fi
}

t_make_no_dash_t() {
	local d out rc
	d="$(case_dir make_no_dash_t)"
	fake_mktemp "$d/bin" record
	out="$(PATH="$d/bin:$PATH" tg_make_tmpdir dashcase "$d" 2>/dev/null)"; rc=$?
	if [ "$rc" -eq 0 ] && [ -f "$d/bin/argv.log" ] && ! grep -qx -- '-t' "$d/bin/argv.log" \
		&& grep -qx -- '-d' "$d/bin/argv.log" && grep -qx -- "$d/dashcase.XXXXXX" "$d/bin/argv.log"; then
		t_pass "t_make_no_dash_t"
	else
		t_fail "t_make_no_dash_t" "rc=$rc argv=$(tr '\n' ' ' < "$d/bin/argv.log" 2>/dev/null)"
	fi
}

t_make_parent() {
	local d out rc
	d="$(case_dir make_parent)"
	mkdir -p "$d/p1" "$d/p2"
	# explicit parent wins over TMPDIR
	out="$(TMPDIR="$d/p2" tg_make_tmpdir parcase "$d/p1" 2>/dev/null)"; rc=$?
	[ "$rc" -eq 0 ] && [ "$(dirname "$out")" = "$(cd "$d/p1" && pwd -P)" ] \
		&& t_pass "t_make_parent (explicit parent)" || t_fail "t_make_parent (explicit parent)" "rc=$rc out=$out"
	# no parent: TMPDIR
	out="$(TMPDIR="$d/p2" tg_make_tmpdir parcase 2>/dev/null)"; rc=$?
	[ "$rc" -eq 0 ] && [ "$(dirname "$out")" = "$(cd "$d/p2" && pwd -P)" ] \
		&& t_pass "t_make_parent (TMPDIR)" || t_fail "t_make_parent (TMPDIR)" "rc=$rc out=$out"
	# no parent, TMPDIR unset: the named fallback (checked through the argv of a
	# fake mktemp — nothing is written to the fallback dir)
	fake_mktemp "$d/bin" fail
	cat > "$d/bin/mktemp" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$d/fallback.argv"
exit 1
STUB
	( unset TMPDIR; PATH="$d/bin:$PATH" tg_make_tmpdir parcase >/dev/null 2>&1 )
	if [ "$(cat "$d/fallback.argv" 2>/dev/null)" = "-d ${TG_DEFAULT_PARENT_FALLBACK}/parcase.XXXXXX" ]; then
		t_pass "t_make_parent (fallback)"
	else
		t_fail "t_make_parent (fallback)" "argv=$(cat "$d/fallback.argv" 2>/dev/null)"
	fi
}

# --- remove -------------------------------------------------------------

# kept <name> <path> <rc> : the path survived and rc was 1
expect_kept() { # <testname> <path> <rc>
	if [ "$3" -eq 1 ] && [ -e "$2" ]; then t_pass "$1"; else t_fail "$1" "rc=$3 exists=$([ -e "$2" ] && echo yes || echo no)"; fi
}

t_remove_ok() {
	local d victim rc
	d="$(case_dir remove_ok)"
	victim="$(tg_make_tmpdir rmcase "$d")" || { t_fail "t_remove_ok" "make failed"; return; }
	mkdir -p "$victim/sub"; : > "$victim/sub/f"
	tg_remove_tmpdir "$victim" 2>/dev/null; rc=$?
	if [ "$rc" -eq 0 ] && [ ! -e "$victim" ]; then t_pass "t_remove_ok"; else t_fail "t_remove_ok" "rc=$rc"; fi
}

t_remove_empty() {
	local d rc
	# the current directory is shaped like a removable one and holds a file: an
	# empty path that fell through to `cd ""` would be exactly it
	d="$(case_dir remove_empty)"; mkdir -p "$d/cwd.abc123"; : > "$d/cwd.abc123/keep"
	( cd "$d/cwd.abc123" && tg_remove_tmpdir "" 2>/dev/null ); rc=$?
	if [ "$rc" -eq 1 ] && [ -f "$d/cwd.abc123/keep" ]; then t_pass "t_remove_empty"; else t_fail "t_remove_empty" "rc=$rc"; fi
}

t_remove_slash() {
	local d p rc all=1
	d="$(case_dir remove_slash)"
	# `rm` is a fake that only logs: a guard that let the root through must not
	# delete anything on the machine this suite runs on
	mkdir -p "$d/bin"
	cat > "$d/bin/rm" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$d/rm.log"
STUB
	chmod +x "$d/bin/rm"
	for p in "/" "//" "///" "/." "/.." "relative.abc123"; do
		PATH="$d/bin:$PATH" tg_remove_tmpdir "$p" 2>/dev/null; rc=$?
		[ "$rc" -eq 1 ] || { all=0; echo "  accepted: [$p] rc=$rc" >&2; }
	done
	if [ "$all" -eq 1 ] && [ ! -e "$d/rm.log" ]; then t_pass "t_remove_slash"; else t_fail "t_remove_slash" "rm was called: $(cat "$d/rm.log" 2>/dev/null | tr '\n' ';')"; fi
}

t_remove_home() {
	local d up home rc_home rc_up
	d="$(case_dir remove_home)"
	up="$d/up.abc123"; home="$up/home.abc123"
	mkdir -p "$home"; : > "$home/keep"
	# the guard remembers the HOME it was loaded under: load it under the fake one
	( HOME="$home"; . "$LIB"; cd "$d" && tg_remove_tmpdir "$home" 2>/dev/null ); rc_home=$?
	( HOME="$home"; . "$LIB"; cd "$d" && tg_remove_tmpdir "$up" 2>/dev/null ); rc_up=$?
	if [ "$rc_home" -eq 1 ] && [ "$rc_up" -eq 1 ] && [ -f "$home/keep" ]; then
		t_pass "t_remove_home"
	else
		t_fail "t_remove_home" "rc=$rc_home/$rc_up kept=$([ -f "$home/keep" ] && echo yes || echo no)"
	fi
}

t_remove_fake_home_inside() {
	# the suites' harness points HOME at a throwaway dir INSIDE its temp dir after
	# loading the guard; cleaning that temp dir up must still work
	local d victim rc
	d="$(case_dir remove_fake_home)"
	victim="$(tg_make_tmpdir fakehome "$d")" || { t_fail "t_remove_fake_home_inside" "make failed"; return; }
	mkdir -p "$victim/home"
	( HOME="$victim/home"; tg_remove_tmpdir "$victim" 2>/dev/null ); rc=$?
	if [ "$rc" -eq 0 ] && [ ! -e "$victim" ]; then t_pass "t_remove_fake_home_inside"; else t_fail "t_remove_fake_home_inside" "rc=$rc"; fi
}

t_remove_repo_root() {
	local d up repo rc_root rc_up rc_in
	d="$(case_dir remove_repo)"
	up="$d/up.abc123"; repo="$up/repo.abc123"
	mkdir -p "$repo/inner.abc123"; : > "$repo/keep"; : > "$repo/inner.abc123/keep"
	( cd "$repo" && git init -q . ) >/dev/null 2>&1 || { t_fail "t_remove_repo_root" "git init failed"; return; }
	( cd "$repo" && tg_remove_tmpdir "$repo" 2>/dev/null ); rc_root=$?
	( cd "$repo" && tg_remove_tmpdir "$up" 2>/dev/null ); rc_up=$?
	( cd "$repo/inner.abc123" && tg_remove_tmpdir "$repo/inner.abc123" 2>/dev/null ); rc_in=$?
	if [ "$rc_root" -eq 1 ] && [ "$rc_up" -eq 1 ] && [ "$rc_in" -eq 1 ] && [ -f "$repo/keep" ] && [ -f "$repo/inner.abc123/keep" ]; then
		t_pass "t_remove_repo_root"
	else
		t_fail "t_remove_repo_root" "rc=$rc_root/$rc_up/$rc_in kept=$([ -f "$repo/keep" ] && echo yes || echo no)"
	fi
}

t_remove_symlink() {
	local d target rc
	d="$(case_dir remove_symlink)"
	target="$d/target.abc123"; mkdir -p "$target"; : > "$target/keep"
	ln -s "$target" "$d/link.abc123"
	tg_remove_tmpdir "$d/link.abc123" 2>/dev/null; rc=$?
	if [ "$rc" -eq 1 ] && [ -L "$d/link.abc123" ] && [ -f "$target/keep" ]; then t_pass "t_remove_symlink"; else t_fail "t_remove_symlink" "rc=$rc"; fi
}

t_remove_bad_basename() {
	local d n rc all=1
	d="$(case_dir remove_basename)"
	for n in plain nodot.abc nolabel.abcdef.x ".abc123" "a.abc-123" "a.abc12"; do
		mkdir -p "$d/$n"; : > "$d/$n/keep"
		tg_remove_tmpdir "$d/$n" 2>/dev/null; rc=$?
		[ "$rc" -eq 1 ] && [ -f "$d/$n/keep" ] || { all=0; echo "  removed or accepted: $n rc=$rc" >&2; }
	done
	if [ "$all" -eq 1 ]; then t_pass "t_remove_bad_basename"; else t_fail "t_remove_bad_basename"; fi
}

t_remove_absent_ok() {
	local d rc
	d="$(case_dir remove_absent)"
	tg_remove_tmpdir "$d/gone.abc123" 2>/dev/null; rc=$?
	[ "$rc" -eq 0 ] && t_pass "t_remove_absent_ok" || t_fail "t_remove_absent_ok" "rc=$rc"
}

t_remove_file_refused() {
	local d rc
	d="$(case_dir remove_file)"
	: > "$d/file.abc123"
	tg_remove_tmpdir "$d/file.abc123" 2>/dev/null; rc=$?
	[ "$rc" -eq 1 ] && [ -f "$d/file.abc123" ] && t_pass "t_remove_file_refused" || t_fail "t_remove_file_refused" "rc=$rc"
}

# --- the caller's pattern ------------------------------------------------

t_caller_pattern_stops() {
	local d rc out err
	d="$(case_dir caller)"
	fake_mktemp "$d/bin" fail
	mkdir -p "$d/cwd.abc123"; : > "$d/cwd.abc123/keep"
	cat > "$d/caller.sh" <<CALLER
#!/usr/bin/env bash
. "$LIB"
T="\$(tg_make_tmpdir callercase)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "\$T"' EXIT
echo AFTER-THE-GUARD
CALLER
	out="$(cd "$d/cwd.abc123" && PATH="$d/bin:$PATH" bash "$d/caller.sh" 2>"$d/err")"; rc=$?
	err="$(cat "$d/err")"
	if [ "$rc" -eq 1 ] && [ -z "$out" ] && printf '%s' "$err" | grep -q '^FATAL: cannot create a temp dir' \
		&& [ -f "$d/cwd.abc123/keep" ]; then
		t_pass "t_caller_pattern_stops"
	else
		t_fail "t_caller_pattern_stops" "rc=$rc out=[$out] cwd-kept=$([ -f "$d/cwd.abc123/keep" ] && echo yes || echo no)"
	fi
}

t_make_ok
t_make_bad_label
t_make_fails_returns_empty
t_make_no_dash_t
t_make_parent
t_remove_ok
t_remove_empty
t_remove_slash
t_remove_home
t_remove_fake_home_inside
t_remove_repo_root
t_remove_symlink
t_remove_bad_basename
t_remove_absent_ok
t_remove_file_refused
t_caller_pattern_stops

t_summary tmpdir-guard
