#!/usr/bin/env bash
# test-approve-gate-change.sh — suite for scripts/approve-gate-change.sh.
#
# CHAIN: none. Every case builds a throwaway repo plus a throwaway BARE repo (file://) under $TMPDIR
#        and runs the tool inside it. The real origin is never asked; nothing here touches this
#        repo's own git config.
#
# The scanner of the push target is a small fake that prints the gate definitions (the tool is tested
# against the agreed interface, not against the real scanner). Variants of it cover every way the
# interface can be wrong.
#
# Terminals: a controlling terminal is made with python3's pty (no BSD/GNU `script`). The "no
# terminal" cases run the tool in a new session with no controlling terminal, and still feed it the
# correct answer on stdin (a socket, so it can also be written to), because that is what an AI or a
# cron job would try.
#
# MUTANTS: APPROVE_TOOL=<path> runs the same cases against a broken copy kept outside the repo
# (tests/approve-gate-change/mutants-approve-gate-change.sh). APPROVE_TEST_NOPTY=1 runs only the cases
# that need no pty (the pure-function cases and everything that goes through --show/--list/--clear
# or fails before a terminal is needed), so the mutation net can run inside safe-run, which refuses ptys.
#
# Usage:  bash tests/approve-gate-change/test-approve-gate-change.sh
# Exit:   0 all pass / 1 any fail

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOL="${APPROVE_TOOL:-$REPO_ROOT/scripts/approve-gate-change.sh}"
[ -f "$TOOL" ] || { echo "FATAL: tool not found at $TOOL" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FATAL: python3 not on PATH (needed for the pty)" >&2; exit 1; }

# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"

# The throwaway repos must not read the operator's git config.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CEILING_DIRECTORIES

NOPTY="${APPROVE_TEST_NOPTY:-}"
KEY="metal.prepush.approved"
ALT_KEY="metal.prepush.altkey"
ZERO40="0000000000000000000000000000000000000000"
A40="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
B40="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
TAB=$'\t'

TOP="$(tg_make_tmpdir approve-gate-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$TOP"' EXIT
PYFILE="$TOP/pty-run.py"
cat > "$PYFILE" <<'PY'
# argv: mode cwd typed out_path tool args...   mode = pty | notty
import os, pty, select, subprocess, sys, time
mode, cwd, typed, out_path, tool = sys.argv[1:6]
cmd = ["bash", tool] + sys.argv[6:]
MARK = "文字を打ってください".encode()
LIMIT = 15
if mode == "notty":
    # stdin is a socket (readable AND writable, like a harness that wires the answer to both ends) with
    # the answer already on it; no controlling terminal (new session).
    import socket
    ours, theirs = socket.socketpair()
    p = subprocess.Popen(cmd, cwd=cwd, stdin=theirs, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, start_new_session=True)
    theirs.close()
    ours.sendall(typed.encode())
    ours.shutdown(socket.SHUT_WR)
    out, _ = p.communicate(timeout=LIMIT)
    ours.settimeout(1)
    try:
        while True:
            more = ours.recv(4096)
            if not more:
                break
            out += more
    except OSError:
        pass
    open(out_path, "wb").write(out)
    sys.exit(p.returncode)
pid, fd = pty.fork()
if pid == 0:
    os.chdir(cwd)
    os.execvp("bash", cmd)
buf, sent, rc = b"", False, None
deadline = time.time() + LIMIT
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 1.0)
    if not ready:
        continue
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    buf += data
    if not sent and MARK in buf:
        os.write(fd, typed.encode())
        sent = True
else:
    os.kill(pid, 9)
    rc = 124
_, status = os.waitpid(pid, 0)
if rc is None:
    rc = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status)
open(out_path, "wb").write(buf)
sys.exit(rc)
PY

# ---- fixtures -----------------------------------------------------------------------------------
WORK=""; R=""; B=""; RUN_N=0
TOOL_RC=""; TOOL_OUT=""

# scanner_text <variant> — the body of the fake scanner of the push target.
scanner_text() {
	local gate=".gitleaks.toml scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh .githooks/pre-push" p
	if [ "$1" = real ]; then cat "$REPO_ROOT/scripts/pre-push-scan.sh"; return; fi	# the repository's own scanner
	printf '#!/usr/bin/env bash\n'
	printf 'if [ "${1:-}" = "--print-gate-definitions" ]; then\n'
	case "$1" in
		noargs) printf 'echo "not an option here" >&2; exit 1\nfi\nexit 1\n'; return ;;
		zero) printf 'exit 0\nfi\nexit 1\n'; return ;;
		alt)
			printf "printf 'protected\\\\tdocs/GATE.md\\\\napproval_key\\\\t%s\\\\n'\n" "$ALT_KEY" ;;
		*)
			for p in $gate; do printf "printf 'protected\\\\t%s\\\\n'\n" "$p"; done
			case "$1" in
				badshape) printf "printf 'protected scripts/x.sh\\\\n'\n" ;;
				unknownkind) printf "printf 'other\\\\tx\\\\n'\n" ;;
				spacepath) printf "printf 'protected\\\\tdocs/a b.md\\\\n'\n" ;;
			esac
			case "$1" in
				nokey) ;;
				twokeys) printf "printf 'approval_key\\\\t%s\\\\napproval_key\\\\t%s.2\\\\n'\n" "$KEY" "$KEY" ;;
				foreignkey) printf "printf 'approval_key\\\\tcore.hooksPath\\\\n'\n" ;;
				*) printf "printf 'approval_key\\\\t%s\\\\n'\n" "$KEY" ;;
			esac ;;
	esac
	if [ "$1" = failrc ]; then printf 'exit 1\n'; else printf 'exit 0\n'; fi
	printf 'fi\nexit 1\n'
}

put() { mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" > "$R/$1"; }
rcommit() {	# rcommit <msg> <path>...
	local msg="$1" p; shift
	for p in "$@"; do
		if [ -e "$R/$p" ]; then rgit add -- "$p" || return 1; fi	# a removed file is already staged by git rm
	done
	rgit commit -qm "$msg"
}
rgit() { git -C "$R" "$@"; }

# setup [scanner variant] — a repo whose origin main = the seed (all gate files present).
setup() {
	WORK="$(tg_make_tmpdir case "$TOP")" || exit 1
	B="$WORK/remote.git"; R="$WORK/repo"
	git init -q --bare "$B"
	git init -q "$R"
	rgit config user.name tester
	rgit config user.email tester@example.invalid
	rgit config commit.gpgsign false
	rgit symbolic-ref HEAD refs/heads/main
	rgit remote add origin "file://$B"
	mkdir -p "$R/scripts/lib" "$R/.githooks" "$R/docs"
	scanner_text "${1:-good}" > "$R/scripts/pre-push-scan.sh"
	printf '# base gitleaks\n' > "$R/.gitleaks.toml"
	printf '# base range\n' > "$R/scripts/lib/push-range.sh"
	printf '# base guard\n' > "$R/scripts/publish-guard.sh"
	printf '# base hook\n' > "$R/.githooks/pre-push"
	printf 'gate doc\n' > "$R/docs/GATE.md"
	printf 'readme\n' > "$R/README"
	rcommit seed .gitleaks.toml scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh .githooks/pre-push docs/GATE.md README
	rgit push -q origin main >/dev/null 2>&1
}

# change_gitleaks — one commit that changes .gitleaks.toml; the tip commit's hash starts with a letter
# (so an upper-case typing differs from the right one).
change_gitleaks() {
	local i=0
	put .gitleaks.toml "# changed gitleaks ${1:-v2}"
	rcommit "change gitleaks" .gitleaks.toml
	while ! rgit rev-parse HEAD | cut -c1-8 | grep -q '[a-f]'; do
		i=$((i + 1)); [ "$i" -le 60 ] || break
		rgit commit -q --amend -m "change gitleaks $i"
	done
}
tip() { rgit rev-parse HEAD; }
base_blob() { rgit rev-parse "origin/main:$1"; }
records() { rgit config --local --get-all "${1:-$KEY}" 2>/dev/null; }
record_count() { records "${1:-$KEY}" | wc -l | tr -d ' '; }
other_config() { rgit config --local --list | grep -v "^${KEY//./\\.}="; }

# run_tool <pty|notty> <typed> <args...>  (cwd = the repo)
run_tool() {
	local mode="$1" typed="$2"; shift 2
	RUN_N=$((RUN_N + 1))
	TOOL_OUT="$WORK/out.$RUN_N"
	python3 -I "$PYFILE" "$mode" "${RUN_CWD:-$R}" "$typed" "$TOOL_OUT" "$TOOL" "$@"
	TOOL_RC=$?
}
typed_ok() { printf '%s\n' "$(tip | cut -c1-8)"; }

# check <name> <want rc> <want records> [<output pattern>]
check() {
	local name="$1" want_rc="$2" want_n="$3" pat="${4:-}"
	t_assert_eq "$name: rc" "$want_rc" "$TOOL_RC"
	[ -z "$want_n" ] || t_assert_eq "$name: records" "$want_n" "$(record_count)"
	if [ -n "$pat" ]; then
		if grep -q -- "$pat" "$TOOL_OUT"; then t_pass "$name: output has [$pat]"; else t_fail "$name: output has [$pat]" "$(head -c 300 "$TOOL_OUT" | tr '\n' ' ')"; fi
	fi
}

# ---- 0. the pure functions (no repo, no pty) ----------------------------------------------------
# Sourcing the tool defines its functions and runs nothing (it runs main only when executed).
fn_rc() { ( . "$TOOL" >/dev/null 2>&1; "$@" ) >/dev/null 2>&1; printf '%s' "$?"; }
FN_TIP="abcdef0123456789abcdef0123456789abcdef01"
t_assert_eq "confirm match: the exact 8 chars" 0 "$(fn_rc approve_is_confirm_match abcdef01 "$FN_TIP")"
t_assert_eq "confirm match: 9 chars" 1 "$(fn_rc approve_is_confirm_match abcdef012 "$FN_TIP")"
t_assert_eq "confirm match: 7 chars" 1 "$(fn_rc approve_is_confirm_match abcdef0 "$FN_TIP")"
t_assert_eq "confirm match: the full hash" 1 "$(fn_rc approve_is_confirm_match "$FN_TIP" "$FN_TIP")"
t_assert_eq "confirm match: upper case" 1 "$(fn_rc approve_is_confirm_match ABCDEF01 "$FN_TIP")"
t_assert_eq "confirm match: space before" 1 "$(fn_rc approve_is_confirm_match " abcdef01" "$FN_TIP")"
t_assert_eq "confirm match: space after" 1 "$(fn_rc approve_is_confirm_match "abcdef01 " "$FN_TIP")"
t_assert_eq "confirm match: empty" 1 "$(fn_rc approve_is_confirm_match "" "$FN_TIP")"
t_assert_eq "confirm match: an empty tip never matches an empty answer" 1 "$(fn_rc approve_is_confirm_match "" "")"
t_assert_eq "confirm match: another 8 chars" 1 "$(fn_rc approve_is_confirm_match abcdef02 "$FN_TIP")"
t_assert_eq "stale record: before differs from the base blob" 0 "$(fn_rc approve_is_stale_record ".gitleaks.toml $A40 $B40" "$B40")"
t_assert_eq "stale record: the base has no such file" 0 "$(fn_rc approve_is_stale_record ".gitleaks.toml $A40 $B40" none)"
t_assert_eq "stale record: before equals the base blob (kept)" 1 "$(fn_rc approve_is_stale_record ".gitleaks.toml $A40 $B40" "$A40")"
t_assert_eq "stale record: a record with no blobs is stale" 0 "$(fn_rc approve_is_stale_record "garbage" "$A40")"

# The record check mirrors the scanner's (gate_approval_valid): a record is usable only when it is one
# line "<listed path> <40 hex> <40 hex>" whose two blobs differ.
fn_rc_paths() { ( . "$TOOL" >/dev/null 2>&1; GATE_PATHS=(.gitleaks.toml scripts/publish-guard.sh); "$@" ) >/dev/null 2>&1; printf '%s' "$?"; }
bad_record_for() {	# bad_record_for <shape> -> BAD_REC  (the shapes of the scanner's case 40d)
	local f=".gitleaks.toml" b="$A40" a="$B40"
	case "$1" in
		two-fields) BAD_REC="$f $b" ;;
		four-fields) BAD_REC="$f $b $a extra" ;;
		double-space) BAD_REC="$f  $b $a" ;;
		short-hex) BAD_REC="$f ${b#?} $a" ;;
		long-hex) BAD_REC="$f $b ${a}0" ;;
		upper-hex) BAD_REC="$f $(printf '%s' "$b" | tr a-f A-F) $a" ;;
		leading-space) BAD_REC=" $f $b $a" ;;
		trailing-space) BAD_REC="$f $b $a " ;;
		tab-separated) BAD_REC="$f"$'\t'"$b"$'\t'"$a" ;;
		trailing-newline) BAD_REC="$f $b $a"$'\n' ;;
		two-lines-in-one) BAD_REC="$f $b $a"$'\n'"$f $b $a" ;;
		empty) BAD_REC="" ;;
		outside-list) BAD_REC="scripts/not-a-gate-file.sh $b $a" ;;
		dot-slash) BAD_REC="./$f $b $a" ;;
		other-case) BAD_REC="$(printf '%s' "$f" | tr a-z A-Z) $b $a" ;;
		same-blob) BAD_REC="$f $b $b" ;;
	esac
}
BAD_SHAPES="two-fields four-fields double-space short-hex long-hex upper-hex leading-space trailing-space tab-separated trailing-newline two-lines-in-one empty outside-list dot-slash other-case same-blob"
t_assert_eq "record check: a good record" 0 "$(fn_rc_paths approve_record_is_valid ".gitleaks.toml $A40 $B40")"
t_assert_eq "record check: a good record for another listed file" 0 "$(fn_rc_paths approve_record_is_valid "scripts/publish-guard.sh $A40 $B40")"
for shape in $BAD_SHAPES; do
	bad_record_for "$shape"
	t_assert_eq "record check: [$shape] is refused" 1 "$(fn_rc_paths approve_record_is_valid "$BAD_REC")"
done

# The base scanner's output is read strictly: anything off the agreed shape is "no approval path".
fn_parse() { ( . "$TOOL" >/dev/null 2>&1; parse_gate_definitions "$1"; rc=$?; printf '%s %s %s' "$rc" "${#GATE_PATHS[@]}" "$GATE_KEY" ) 2>/dev/null; }
fn_parse_rc() { fn_parse "$1" | cut -d" " -f1; }
P_LINES="protected${TAB}a.toml"$'\n'"protected${TAB}scripts/b.sh"
K_LINE="approval_key${TAB}metal.prepush.x"
t_assert_eq "definitions: the agreed shape" "0 2 metal.prepush.x" "$(fn_parse "$P_LINES"$'\n'"$K_LINE")"
t_assert_eq "definitions: a key outside the prefix" 1 "$(fn_parse_rc "$P_LINES"$'\n'"approval_key${TAB}core.hooksPath")"
t_assert_eq "definitions: the prefix alone is not a key" 1 "$(fn_parse_rc "$P_LINES"$'\n'"approval_key${TAB}metal.prepush.")"
t_assert_eq "definitions: a line without a tab" 1 "$(fn_parse_rc "$P_LINES"$'\n'"protected scripts/x.sh"$'\n'"$K_LINE")"
t_assert_eq "definitions: an unknown kind" 1 "$(fn_parse_rc "$P_LINES"$'\n'"other${TAB}x"$'\n'"$K_LINE")"
t_assert_eq "definitions: a path with a space" 1 "$(fn_parse_rc "$P_LINES"$'\n'"protected${TAB}docs/a b.md"$'\n'"$K_LINE")"
t_assert_eq "definitions: two keys" 1 "$(fn_parse_rc "$P_LINES"$'\n'"$K_LINE"$'\n'"approval_key${TAB}metal.prepush.y")"
t_assert_eq "definitions: no key" 1 "$(fn_parse_rc "$P_LINES")"
t_assert_eq "definitions: no protected file" 1 "$(fn_parse_rc "$K_LINE")"
t_assert_eq "definitions: empty output" 1 "$(fn_parse_rc "")"
t_assert_eq "definitions: an empty line inside" 1 "$(fn_parse_rc "$P_LINES"$'\n'$'\n'"$K_LINE")"

# What the operator reads is the diff with control and direction-changing characters shown as "?".
fn_neutralise() { printf "$1" | ( . "$TOOL" >/dev/null 2>&1; approve_neutralise_text ) | od -An -tx1 | tr -d ' \n'; }
t_assert_eq "neutralise: C1, direction marks, bad bytes and CR become ?; Japanese, tab, newline stay" \
	"613f623f63e697a5093f0a" "$(fn_neutralise 'a\xe2\x80\xaeb\xc2\x9bc\xe6\x97\xa5\t\xff\n')"
t_assert_eq "neutralise: every listed direction character" "3f3f3f3f3f3f3f3f3f3f" \
	"$(fn_neutralise '\xe2\x80\x8e\xe2\x80\x8f\xe2\x80\xaa\xe2\x80\xab\xe2\x80\xac\xe2\x80\xad\xe2\x80\xae\xe2\x81\xa6\xe2\x81\xa9\xc2\x9f')"
t_assert_eq "neutralise: neighbours of the ranges stay (U+00A0, U+2010, U+202F)" "c2a0e28090e280af" \
	"$(fn_neutralise '\xc2\xa0\xe2\x80\x90\xe2\x80\xaf')"
t_assert_eq "neutralise: NUL and DEL become ?" "3f3f" "$(fn_neutralise '\x00\x7f')"

# ---- 1. the terminal ----------------------------------------------------------------------------
setup; change_gitleaks
run_tool notty "$(typed_ok)"$'\n' "$(tip)"
check "no terminal (answer on stdin)" 1 0 "端末を開けない"

if [ -z "$NOPTY" ]; then
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "right 8 chars" 0 1 "承認を記録した"
line="$(records)"
base_b="$(base_blob .gitleaks.toml)"; tip_b="$(rgit rev-parse "$(tip):.gitleaks.toml")"
t_assert_eq "record is <path> <blob before> <blob after>" ".gitleaks.toml $base_b $tip_b" "$line"
case "$line" in
	".gitleaks.toml "[0-9a-f]*" "[0-9a-f]*) t_pass "record shape: path, 40 hex, 40 hex" ;;
	*) t_fail "record shape" "$line" ;;
esac

run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "approving again keeps one record" 0 1 "承認を記録した"

wrong="$(tip | cut -c1-8 | tr '0-9a-f' '1-9a-f0')"
for case_name in wrong empty nine full space_before space_after upper eof; do
	rgit config --local --unset-all "$KEY" 2>/dev/null
	case "$case_name" in
		wrong) typed="$wrong"$'\n' ;;
		empty) typed=$'\n' ;;
		nine) typed="$(tip | cut -c1-9)"$'\n' ;;
		full) typed="$(tip)"$'\n' ;;
		space_before) typed=" $(tip | cut -c1-8)"$'\n' ;;
		space_after) typed="$(tip | cut -c1-8) "$'\n' ;;
		upper) typed="$(tip | cut -c1-8 | tr 'a-f' 'A-F')"$'\n' ;;
		eof) typed=$'\x04' ;;
	esac
	run_tool pty "$typed" "$(tip)"
	check "typed [$case_name]" 1 0 "何も書いていない"
done
fi

# ---- 2. --show ----------------------------------------------------------------------------------
setup; change_gitleaks "unique-change-line"
rgit config --local --add "$KEY" ".gitleaks.toml $A40 $B40"
run_tool notty "" --show "$(tip)"
check "--show needs no terminal" 0 1 "+# changed gitleaks unique-change-line"
grep -q "$(tip)" "$TOOL_OUT" && t_pass "--show prints the tip hash" || t_fail "--show prints the tip hash"
t_assert_eq "--show keeps a stale record" ".gitleaks.toml $A40 $B40" "$(records)"

setup; put .gitleaks.toml "# esc $(printf '\033')[31mred$(printf '\r')back"; rcommit esc .gitleaks.toml
run_tool notty "" --show "$(tip)"
check "--show: control characters are neutralised" 0 0 "red"
[ "$(tr -cd '\033\r' < "$TOOL_OUT" | wc -c | tr -d ' ')" = 0 ] && t_pass "--show: no ESC or CR in the output" || t_fail "--show: no ESC or CR in the output"

setup; change_gitleaks "v2"; change_gitleaks "v3"
run_tool notty "" --show "$(tip)"
check "a gate file changed twice on the way (--show)" 1 0 "2 回以上"

# A file that is changed and changed back: tip = base for it, but the scanner refuses the middle commit.
setup; change_gitleaks "v2"; put .gitleaks.toml "# base gitleaks"; rcommit "change it back" .gitleaks.toml
run_tool notty "" --show "$(tip)"
check "a gate file changed and changed back on the way (--show)" 1 0 "変えて戻している"

# The base is the repository's REAL scanner (the other cases use a fake one that prints the same
# definitions): the tool reads the real --print-gate-definitions, shows the change, records the approval.
setup real; change_gitleaks "unique-change-line"
run_tool notty "" --show "$(tip)"
check "real scanner as the base: --show" 0 0 "+# changed gitleaks unique-change-line"
if [ -z "$NOPTY" ]; then
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "real scanner as the base: approve" 0 1 "承認を記録した"
t_assert_eq "real scanner as the base: record is <path> <blob before> <blob after>" ".gitleaks.toml $(base_blob .gitleaks.toml) $(rgit rev-parse "$(tip):.gitleaks.toml")" "$(records)"
fi

# A gate file with a NUL byte, or marked -diff in the attributes, still shows its changed lines in full.
setup; printf 'before-nul\0after\nchanged-line-nul\n' > "$R/.gitleaks.toml"; rcommit "nul" .gitleaks.toml
run_tool notty "" --show "$(tip)"
check "--show: a gate file with a NUL byte shows its lines" 0 0 "+changed-line-nul"
[ "$(grep -c 'Binary files' "$TOOL_OUT")" = 0 ] && t_pass "--show: NUL file: not a 'Binary files' line" || t_fail "--show: NUL file: not a 'Binary files' line"
[ "$(tr -cd '\000' < "$TOOL_OUT" | wc -c | tr -d ' ')" = 0 ] && t_pass "--show: NUL file: no NUL byte in the output" || t_fail "--show: NUL file: no NUL byte in the output"

setup; printf '.gitleaks.toml -diff\n' > "$R/.git/info/attributes"; put .gitleaks.toml "changed-line-attr"; rcommit "attr" .gitleaks.toml
run_tool notty "" --show "$(tip)"
check "--show: a -diff gate file shows its lines" 0 0 "+changed-line-attr"
[ "$(grep -c 'Binary files' "$TOOL_OUT")" = 0 ] && t_pass "--show: -diff file: not a 'Binary files' line" || t_fail "--show: -diff file: not a 'Binary files' line"

setup; printf '# bidi \xe2\x80\xaeevil c1 \xc2\x9bx \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e line\n' > "$R/.gitleaks.toml"; rcommit "bidi" .gitleaks.toml
run_tool notty "" --show "$(tip)"
check "--show: direction and C1 characters" 0 0 "# bidi ?evil c1 ?x"
[ "$(LC_ALL=C grep -c "$(printf '\xe2\x80\xae')\|$(printf '\xc2\x9b')" "$TOOL_OUT")" = 0 ] && t_pass "--show: U+202E and U+009B are not in the output" || t_fail "--show: U+202E and U+009B are not in the output"
[ "$(LC_ALL=C grep -c "$(printf '\xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e')" "$TOOL_OUT")" -ge 1 ] && t_pass "--show: Japanese text is shown as it is" || t_fail "--show: Japanese text is shown as it is"

if [ -z "$NOPTY" ]; then
# ---- 3. the design's table for the tool ---------------------------------------------------------
setup; change_gitleaks; rgit remote remove origin
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "no push target" 1 0 "送り先"

setup; change_gitleaks; git --git-dir="$B" update-ref -d refs/heads/main
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "push target has no main" 1 0 "送り先"

setup; change_gitleaks
git clone -q -b main "file://$B" "$WORK/other" 2>/dev/null
(cd "$WORK/other" && git config user.name o && git config user.email o@example.invalid && git config commit.gpgsign false && echo n > n && git add n && git commit -qm other && git push -q origin HEAD:main)
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "base not in the local repo" 1 0 "fetch"

setup; put README "x"; rcommit x README; rgit push -q origin main >/dev/null 2>&1
rgit reset -q --hard HEAD~1; change_gitleaks
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "tip is not a descendant of the base" 1 0 "子孫でない"

setup; change_gitleaks
run_tool pty "x" "HEAD:README"
check "tip is a blob, not a commit" 1 0 "commit でない"
run_tool pty "x" "no-such-rev"
check "tip does not exist" 1 0 "commit でない"

for variant in noargs zero badshape unknownkind nokey twokeys foreignkey failrc spacepath; do
	setup "$variant"; change_gitleaks
	run_tool pty "$(typed_ok)"$'\n' "$(tip)"
	check "base scanner variant [$variant]" 1 0 "承認の道を持っていない"
done
setup; change_gitleaks; rgit rm -q scripts/pre-push-scan.sh; rcommit "no scanner" scripts/pre-push-scan.sh
rgit push -q origin main >/dev/null 2>&1; change_gitleaks "v3"
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "base has no scanner at all" 1 0 "承認の道を持っていない"

setup; rgit rm -q .githooks/pre-push; rcommit "remove hook" .githooks/pre-push
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "gate file removed in the tip (after = none)" 1 0 "足す・消す"

setup; rgit rm -q .githooks/pre-push; rcommit "remove hook" .githooks/pre-push; rgit push -q origin main >/dev/null 2>&1
put .githooks/pre-push "# back"; rcommit "add hook" .githooks/pre-push
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "gate file new in the tip (before = none)" 1 0 "足す・消す"

setup; change_gitleaks "v2"; change_gitleaks "v3"
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "a gate file changed twice on the way" 1 0 "2 回以上"

setup; change_gitleaks "v2"; put README "again"; rcommit "touch readme" README
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "changed once, later commits touch other files" 0 1 "承認を記録した"

setup; put README "only readme"; rcommit "readme" README
run_tool pty "x" "$(tip)"
check "nothing to approve" 0 0 "承認するものは無い"
[ "$(grep -c "文字を打ってください" "$TOOL_OUT")" = 0 ] && t_pass "nothing to approve: no prompt" || t_fail "nothing to approve: no prompt"

setup; put .gitleaks.toml "# two files 1"; put scripts/publish-guard.sh "# two files 2"; rcommit "two gate files" .gitleaks.toml scripts/publish-guard.sh
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "two gate files change together" 0 2
t_assert_eq "one record per file" ".gitleaks.toml
scripts/publish-guard.sh" "$(records | cut -d' ' -f1 | sort)"
t_assert_eq "record of the second file: before = base blob" "$(base_blob scripts/publish-guard.sh)" "$(records | grep '^scripts/publish-guard.sh ' | cut -d' ' -f2)"

# The tip changes the scanner itself: the definitions still come from the BASE scanner.
setup; scanner_text noargs > "$R/scripts/pre-push-scan.sh"; rcommit "tip scanner is broken" scripts/pre-push-scan.sh
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "definitions come from the base, not the tip" 0 1 "承認を記録した"

# The list of gate files and the key are not in the tool: a different base scanner, a different answer.
setup alt; change_gitleaks; put docs/GATE.md "gate doc changed"; rcommit "doc" docs/GATE.md
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "other definitions: only the listed file is recorded, under the listed key" 0 0 "docs/GATE.md"
t_assert_eq "other definitions: record under the other key" "1" "$(record_count "$ALT_KEY")"
t_assert_eq "other definitions: the record is for the listed file" "docs/GATE.md" "$(records "$ALT_KEY" | cut -d' ' -f1)"

# Changed and changed back, through the approving type.
setup; change_gitleaks "v2"; put .gitleaks.toml "# base gitleaks"; rcommit "change it back" .gitleaks.toml
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "a gate file changed and changed back on the way" 1 0 "変えて戻している"
fi

if [ -z "$NOPTY" ]; then
# ---- 4. existing records ------------------------------------------------------------------------
setup; change_gitleaks
rgit config --local --add "$KEY" ".gitleaks.toml $A40 $B40"
rgit config --local --add "$KEY" "scripts/lib/push-range.sh $(base_blob scripts/lib/push-range.sh) $B40"
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
check "stale record is dropped, a valid one for another file stays" 0 2 "承認を記録した"
[ "$(records | grep -c "$A40")" = 0 ] && t_pass "the stale record is gone" || t_fail "the stale record is gone"
[ "$(records | grep -c '^scripts/lib/push-range.sh ')" = 1 ] && t_pass "the valid record stays" || t_fail "the valid record stays"

for shape in $BAD_SHAPES; do
	bad_record_for "$shape"
	setup; change_gitleaks
	rgit config --local --add "$KEY" "$BAD_REC"
	before_cfg="$(rgit config --local --list)"
	run_tool pty "$(typed_ok)"$'\n' "$(tip)"
	check "malformed record [$shape]" 1 "" "壊れている"
	t_assert_eq "malformed record [$shape]: config unchanged" "$before_cfg" "$(rgit config --local --list)"
done

setup; change_gitleaks
rgit config --local --add metal.prepush.pin.x "keep-me"
before_other="$(other_config)"
run_tool pty "$(typed_ok)"$'\n' "$(tip)"
t_assert_eq "approving writes nothing but the approval key" "$before_other" "$(other_config)"
t_assert_eq "approval record exists" "1" "$(record_count)"

fi

# ---- 5. --list / --clear ------------------------------------------------------------------------
setup
run_tool notty "" --list
check "--list with no records" 0 0
rgit config --local --add "$KEY" ".gitleaks.toml $A40 $B40"
run_tool notty "" --list
check "--list prints the record" 0 1 "$A40"
run_tool notty "" --clear
check "--clear removes all" 0 0
run_tool notty "" --clear
check "--clear with no records" 0 0

setup
rgit config --local --add metal.prepush.pin.x "keep-me"
rgit config --local --add "$KEY" ".gitleaks.toml $A40 $B40"
rgit config --local --add "$ALT_KEY" "x $A40 $B40"
scanner_text alt > "$R/scripts/pre-push-scan.sh"
run_tool notty "" --list
check "--list takes the key from the working tree scanner" 0 1 "x $A40 $B40"
[ "$(grep -c '^.gitleaks.toml' "$TOOL_OUT")" = 0 ] && t_pass "--list shows only that key's records" || t_fail "--list shows only that key's records"
run_tool notty "" --clear
check "--clear removes only that key" 0 1
t_assert_eq "--clear: the other key stays" "1" "$(record_count "$KEY")"
t_assert_eq "--clear: the alt key is gone" "0" "$(record_count "$ALT_KEY")"
t_assert_eq "--clear: unrelated config stays" "keep-me" "$(rgit config --local --get metal.prepush.pin.x)"
rm -f "$R/scripts/pre-push-scan.sh"
run_tool notty "" --list
check "--list: no scanner in the working tree" 1 "" "作業ツリーの scanner"
scanner_text noargs > "$R/scripts/pre-push-scan.sh"
run_tool notty "" --clear
check "--clear: the working tree scanner has no definitions" 1 "" "作業ツリーの scanner"

# ---- 6. usage -----------------------------------------------------------------------------------
setup; change_gitleaks
for args in "" "--show" "--bogus" "$(tip) $(tip)" "--list x" "--clear x" "--list --clear" "--show --list"; do
	# shellcheck disable=SC2086
	run_tool notty "" $args
	t_assert_eq "usage error [$args]" 2 "$TOOL_RC"
done
t_assert_eq "usage errors wrote nothing" 0 "$(record_count)"
RUN_CWD="$TOP" GIT_CEILING_DIRECTORIES="$TOP" run_tool notty "" --list
check "outside a git working tree" 1 "" "作業ツリー"

t_summary approve-gate-change
