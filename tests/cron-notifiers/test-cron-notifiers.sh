#!/usr/bin/env bash
# test-cron-notifiers.sh — tests for tests/cron-notifiers/list_cron_notifiers.py
# (spec: docs/superpowers/specs/2026-12-03-cron-entry-conservation-design.md, chapters 7-9).
#
# Cases that read hand-written rendered dirs under tests/cron-notifiers/fixtures/ (P1 P2 P5 P6 P7 P8 P9 P10 P14 P15 P16, the input /
# render failures X1 X2, X3: a pattern that does not match ends safe, and the gaps / conservation cases of the review: A1-A5 rows and the two
# conservation checks, fixtures/gaps and conservation_probe.py), and the cases that render first:
#   P3 P4  made-up installers (fixtures/render/) rendered by cron_render_all (heredoc), then the tool
#   P11    the real repo rendered by cron_render_all, then the tool: the result is the table P11_* below
#   P12    the tool's output and the table in the document (DOC_REL) say the same thing
# (P13, the lint suite's result after the move, is held by tests/cron-generators-lint/test-cron-render.sh.)
# One function per case group (case_*).
#
# CHAIN: none — reads fixtures and the repo, writes only into one temp dir. Never touches /etc/cron.d, a crontab or a host.
#
# Usage:  bash tests/cron-notifiers/test-cron-notifiers.sh
#         CRON_NOTIFIERS_PRINT_DOC=1 bash tests/cron-notifiers/test-cron-notifiers.sh   prints the table block the document must hold (P12) and exits
# The mutant runner points three things at mutated copies: CRON_NOTIFIERS_TOOL (the tool), CRON_RENDER_LIB (the render lib),
# CRON_NOTIFIERS_DOC (the document); unset, the real ones are used.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
TOOL="${CRON_NOTIFIERS_TOOL:-$HERE/list_cron_notifiers.py}"
FIX="$HERE/fixtures"
CRON_RENDER_LIB="${CRON_RENDER_LIB:-$REPO_ROOT/tests/lib/cron-render.sh}"
DOC="${CRON_NOTIFIERS_DOC:-$REPO_ROOT/docs/MONITORING_NOTIFY_CALLERS.md}"

# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
# the lib keeps its own copy of this root when it is not loaded from tests/lib (a mutated copy)
CRON_RENDER_REPO_ROOT="$REPO_ROOT"
# shellcheck source=tests/lib/cron-render.sh
. "$CRON_RENDER_LIB"

readonly OUT_CRON_NOTIFIERS="cron-notifiers.tsv"
readonly OUT_NOT_NOTIFIERS="not-cron-notifiers.tsv"
readonly OUT_ENV_SETTINGS="env-settings.tsv"
readonly OUT_COUNTS="counts.txt"
readonly EXIT_OK=0 EXIT_INPUT_MISSING=2 EXIT_NOT_CONSERVED=3 EXIT_RENDER_FAILED=4

# ---------------------------------------------------------------- definition table: P11 and P12 (the only place these are written)
# P11 — what the tool says about the real repo. Design 14.6: against the 64475e0 tool (9.3a) the only differences are the ones below.
# Counts are rows of the tool's own files; the list below is the whole expectation (a different result means stop and ask, not edit this table).
readonly P11_COUNTS="files=14 cron=15 lines=223 unknown_lines=0 unknown_segments=0 rows=26 transition=3 unknown_rows=12 daily=11 not_rows=4"
# each entry: name, file (rows = cron-notifiers.tsv, not = not-cron-notifiers.tsv, env = env-settings.tsv), awk condition, rows wanted
P11_ROWS=(
	"P11 notify-anchor-transition.sh is reached by two transition rows"  rows '$5=="scripts/notify-anchor-transition.sh" && $7=="transition"' 2
	"P11 three transition rows in all"                                   rows '$7=="transition"' 3
	"P11 metal-anomalies is one row (the editor is laid over it)"        rows '$2=="metal-anomalies"' 1
	"P11 no row carries a separate web-origin cron name"                 rows '$2 ~ /web-origin/' 0
	"P11 the flush cron of the web host is not a notifier"               not  '$2=="metal-fy-external-watch" && $4=="scripts/notify-flush.sh"' 1
	"P11 metal-node-info is not a notifier"                              not  '$2=="metal-node-info"' 1
	"P11 metal-notify-flush is not a notifier"                           not  '$2=="metal-notify-flush"' 1
	"P11 metal-server-status is not a notifier"                          not  '$2=="metal-server-status"' 1
	"P11 metal-server-status has no unknown row (its env value is a setting)" rows '$2=="metal-server-status"' 0
	"P11 the container name of metal-server-status is a setting"         env  '$2=="metal-server-status" && $3=="METALGO_CONTAINER"' 1
	"P11 seven host-only crons are unknown rows"                         rows '$6=="unknown:host-only"' 7
	"P11 the cron.daily script is one unknown row"                       rows '$2=="check-validator-period" && $6=="unknown:periodic-script"' 1
	"P11 the four home-directory paths of the web host are unknown:var-path"      rows '$2=="metal-fy-external-watch" && $6=="unknown:var-path"' 4
	"P11 there is no other unknown row (7 + 1 + 4)"                      rows '$7=="unknown"' 12
	"P11 one all-crons row stands for the failure notices"               rows '$6=="all-crons"' 1
)

# P12 — the document's table is the tool's output seen through this definition (the tool's tsv columns: 1 line_key, 2 cron, 3 installer,
# 4 entry, 5 reaches, 6 how, 7 relation, 8 machine). A row of relation transition or unknown, and the all-crons row, is listed once per
# distinct (cron .. machine) with a count; the rows of relation daily are only counted.
readonly DOC_BEGIN='<!-- cron-notifiers:begin -->'
readonly DOC_END='<!-- cron-notifiers:end -->'
readonly DOC_TABLE_HEADER='| Cron | Installer | Entry | Reaches `fyd_notify` in | How | Relation | Runs on | Rows |'
readonly DOC_TABLE_RULE='|---|---|---|---|---|---|---|---|'
readonly DOC_DAILY_LABEL='Rows of relation `daily` (counted, not listed):'
readonly DOC_LISTED_AWK='$7=="transition" || $7=="unknown" || $6=="all-crons"'
readonly DOC_DAILY_AWK='$7=="daily" && $6!="all-crons"'

WORK="$(tg_make_tmpdir cron-notifiers-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
teardown() { tg_remove_tmpdir "$WORK"; }
trap teardown EXIT

if [ ! -f "$TOOL" ]; then
	t_fail "tool exists" "missing: $TOOL"
	t_summary cron-notifiers
	exit 1
fi

# run_tool <repo> <registry> <rendered dir> <out dir>   -> sets RC and ERR (stderr text)
run_tool() {
	ERR="$(python3 "$TOOL" --repo "$1" --registry "$2" --rendered "$3" --out "$4" 2>&1 >/dev/null)"
	RC=$?
}

# assert_input_error <name>   RC must be 2 and the message must come from the tool, not from python failing to find a script
assert_input_error() {
	if [ "$RC" -eq "$EXIT_INPUT_MISSING" ] && [ "${ERR#list_cron_notifiers: }" != "$ERR" ]; then
		t_pass "$1"
	else
		t_fail "$1" "rc=$RC stderr=$ERR"
	fi
}

# tsv_count <file> <awk condition>   (fields are tab separated; a missing file counts 0)
tsv_count() {
	[ -f "$1" ] || { echo 0; return; }
	awk -F'\t' "$2 { n++ } END { print n + 0 }" "$1"
}

# tsv_has <name> <file> <awk condition>   exactly one row must match
tsv_has() {
	t_assert_eq "$1" 1 "$(tsv_count "$2" "$3")"
}

# tsv_has_none <name> <file> <awk condition>
tsv_has_none() {
	t_assert_eq "$1" 0 "$(tsv_count "$2" "$3")"
}

# counts_value <out dir> <key>
counts_value() {
	[ -f "$1/$OUT_COUNTS" ] || { echo "none"; return; }
	sed -n "s/^$2=//p" "$1/$OUT_COUNTS"
}

# fixture_copy <case> <name>  -> a writable copy of a fixture case under WORK, path printed
fixture_copy() {
	local dst="$WORK/copy-$2"
	cp -R "$FIX/$1" "$dst"
	printf '%s' "$dst"
}

# render_into <repo root> <registry> <out dir>   -> sets RENDER_RC and RENDER_ERR (the lib's repo and registry are changed only inside the subshell)
render_into() {
	RENDER_ERR="$( ( CRON_RENDER_REPO_ROOT="$1"; CRON_REGISTRY_PATH="$2"; cron_render_all "$3" ) 2>&1 >/dev/null )"
	RENDER_RC=$?
}

# doc_expected_block <cron-notifiers.tsv>   the block the document must hold (markers included), made from the tool's output
doc_expected_block() {
	local tsv="$1"
	printf '%s\n%s\n%s\n' "$DOC_BEGIN" "$DOC_TABLE_HEADER" "$DOC_TABLE_RULE"
	awk -F'\t' -v OFS='\t' "$DOC_LISTED_AWK"' { print $2, $3, $4, $5, $6, $7, $8 }' "$tsv" | LC_ALL=C sort | uniq -c \
		| awk '{ n = $1; sub(/^ *[0-9]+ /, ""); m = split($0, c, "\t"); line = "|"; for (i = 1; i <= m; i++) line = line " `" c[i] "` |"; print line " " n " |" }'
	printf '\n%s %s\n%s\n' "$DOC_DAILY_LABEL" "$(tsv_count "$tsv" "$DOC_DAILY_AWK")" "$DOC_END"
}

# doc_actual_block <document>   the lines from the begin marker to the end marker (markers included); nothing unless both are there
doc_actual_block() {
	awk -v b="$DOC_BEGIN" -v e="$DOC_END" '$0 == b { on = 1; text = "" } on { text = text $0 "\n" } $0 == e && on { printf "%s", text; exit }' "$1"
}

# ---------------------------------------------------------------- lines: P1 P2 P5 P7 X2 (7.1 / 7.2 / 7.3 tables)
case_lines() {
	local f="$FIX/lines" out="$WORK/out-lines" cn
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered" "$out"
	t_assert_eq "lines: exit 0 (unknown rows do not fail the run)" "$EXIT_OK" "$RC"
	cn="$out/$OUT_CRON_NOTIFIERS"

	# P1 line conservation: 15 lines = 1 blank + 1 comment + 4 env + 8 cron + 1 unknown
	t_assert_eq "P1 lines total" 15 "$(counts_value "$out" lines)"
	t_assert_eq "P1 blank" 1 "$(counts_value "$out" blank)"
	t_assert_eq "P1 comment" 1 "$(counts_value "$out" comment)"
	t_assert_eq "P1 env" 4 "$(counts_value "$out" env)"
	t_assert_eq "P1 cron" 8 "$(counts_value "$out" cron)"
	t_assert_eq "P1 unknown lines" 1 "$(counts_value "$out" unknown_lines)"
	tsv_has "P1 a line of no known form is an unknown row" "$cn" '$1=="lines:11" && $6=="unknown:not-a-cron-line"'

	# segment conservation: 13 = 4 frame + 2 harmless + 3 entry + 4 unknown
	t_assert_eq "P2 segments total" 13 "$(counts_value "$out" segments)"
	t_assert_eq "P2 frame" 4 "$(counts_value "$out" frame)"
	t_assert_eq "P2 harmless" 2 "$(counts_value "$out" harmless)"
	t_assert_eq "P2 entry" 3 "$(counts_value "$out" entry)"
	t_assert_eq "P2 unknown segments" 4 "$(counts_value "$out" unknown_segments)"

	# P2 an unlisted command is an unknown row, never silently harmless
	tsv_has "P2 docker is unknown:unlisted-command (and the cd before it is not)" "$cn" '$1=="lines:8" && $4=="docker" && $6=="unknown:unlisted-command"'
	tsv_has_none "P2 the cd of that line makes no row of its own" "$cn" '$1=="lines:8" && $4=="cd"'

	# the frame of a normal cron line is not an entry: only the job reaches fyd_notify
	tsv_has "frame: the job of the framed line is the one entry row" "$cn" '$1=="lines:7" && $4 ~ /scripts\/run-daily.sh$/ && $6=="cron:run-daily.sh(i)" && $7=="daily"'
	tsv_has_none "frame: notify-cron-rc.sh is never a per-line entry" "$cn" '$1 ~ /^lines:/ && $4 ~ /notify-cron-rc.sh/'
	tsv_has "frame: one all-crons row stands for every failure notice" "$cn" '$6=="all-crons" && $4=="scripts/notify-cron-rc.sh"'

	# P5 bash -c is unknown
	tsv_has "P5 bash -c is unknown:inline-shell" "$cn" '$1=="lines:9" && $6 ~ /^unknown:inline-shell/'
	tsv_has_none "P5 bash -c reaches no entry row" "$cn" '$1=="lines:9" && $6 !~ /^unknown:/'

	# P7 an @daily schedule is a cron line (its entry is followed)
	t_assert_eq "P7 @daily line is not an unknown line" 0 "$(tsv_count "$cn" '$1=="lines:10" && $6=="unknown:not-a-cron-line"')"
	tsv_has "P7 @daily entry is followed (helper.sh does not notify)" "$out/$OUT_NOT_NOTIFIERS" '$1=="lines:10" && $4 ~ /scripts\/helper.sh$/'

	# X2 shlex failure: the whole line is one unknown row
	tsv_has "X2 an unterminated quote is unknown:unparsable" "$cn" '$1=="lines:12" && $6=="unknown:unparsable"'

	# the other 7.2 / 7.3 rows
	tsv_has "7.2 a script that is not in the repo is unknown:not-in-repo" "$cn" '$1=="lines:13" && $6=="unknown:not-in-repo"'
	tsv_has "7.2 a line with no entry at all is unknown:no-entry" "$cn" '$1=="lines:15" && $6=="unknown:no-entry"'
	tsv_has "7.2 a leading env and a trailing | logger leave the entry" "$out/$OUT_NOT_NOTIFIERS" '$1=="lines:14" && $4 ~ /scripts\/helper.sh$/'
	tsv_has "7.3 an env value that is a script is an entry (src=env)" "$cn" '$1=="lines:4" && $6=="env:cycle-x.sh(i)" && $7=="transition"'
	tsv_has "7.3 an env value with a variable left is unknown:var-path" "$cn" '$1=="lines:6" && $6=="unknown:var-path"'
	t_assert_eq "7.3 plain env values are kept as settings (3 rows, not dropped)" 3 "$(tsv_count "$out/$OUT_ENV_SETTINGS" '1')"
	tsv_has "7.3 a setting row names the variable" "$out/$OUT_ENV_SETTINGS" '$1=="lines:5" && $3=="FYD_SHELL"'
}

# ---------------------------------------------------------------- walk: P6 P10 P15 + the i / iii / var / direct edges (7.5)
case_walk() {
	local f="$FIX/walk" out="$WORK/out-walk" cn nn
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered" "$out"
	t_assert_eq "walk: exit 0" "$EXIT_OK" "$RC"
	cn="$out/$OUT_CRON_NOTIFIERS"
	nn="$out/$OUT_NOT_NOTIFIERS"

	# P6 a variable called at the head of a line that the file never assigns is a mark
	tsv_has "P6 unassigned head variable is unknown:var-path:<file>" "$cn" '$1=="walk:1" && $6=="unknown:var-path:drv-var.sh"'
	tsv_has_none "P6 and it is not in the not-notifier list" "$nn" '$1=="walk:1"'

	# P15 the next line of a continued line is not a head-of-line call
	tsv_has "P15 a continued curl line leaves no mark (external list)" "$nn" '$1=="walk:2" && $4 ~ /curl-continued.sh$/'
	tsv_has_none "P15 and no unknown row" "$cn" '$1=="walk:2"'

	# P10 a fyd_notify in a comment line is not a call
	tsv_has "P10 comment-only fyd_notify: external list" "$nn" '$1=="walk:3" && $4 ~ /commented.sh$/'
	tsv_has_none "P10 and no notifier row" "$cn" '$1=="walk:3"'

	# iii: a lib function that calls fyd_notify reaches the file that calls the function
	tsv_has "iii route through a lib function" "$cn" '$1=="walk:4" && $5=="scripts/uses-lib.sh" && $6=="cron:chain-top.sh>bash:uses-lib.sh(iii:send_note@scripts/lib/notify-lib.sh)" && $7=="daily"'

	# bash -c inside a followed script is a mark
	tsv_has "inline shell in a followed script is unknown:inline-shell:<file>" "$cn" '$1=="walk:5" && $6=="unknown:inline-shell:inline-mark.sh"'

	# a head variable that the file assigns a script is an edge; relation = transition (cycle in the name)
	tsv_has "assigned head variable is an edge" "$cn" '$1=="walk:6" && $5=="scripts/cycle-driver.sh" && $6=="cron:resolved-var.sh>var:cycle-driver.sh(i)" && $7=="transition"'

	# a direct x.sh at the head of a line is an edge
	tsv_has "direct call is an edge" "$cn" '$1=="walk:7" && $5=="scripts/direct-callee.sh" && $6=="cron:direct-top.sh>direct:direct-callee.sh(i)"'
}

# ---------------------------------------------------------------- registry: P8 (7.6)
case_registry() {
	local f="$FIX/registry" out
	out="$WORK/out-registry-ok"
	run_tool "$f/repo" "$f/registry-ok.tsv" "$f/rendered" "$out"
	t_assert_eq "P8 control: a complete registry exits 0" "$EXIT_OK" "$RC"

	out="$WORK/out-registry-unreg"
	run_tool "$f/repo" "$f/registry-unregistered.tsv" "$f/rendered" "$out"
	t_assert_eq "P8 a candidate missing from the registry exits 3" "$EXIT_NOT_CONSERVED" "$RC"
	case "$ERR" in
		*scripts/install-rogue.sh*) t_pass "P8 the message names the unregistered file" ;;
		*) t_fail "P8 the message names the unregistered file" "stderr=$ERR" ;;
	esac

	out="$WORK/out-registry-stale"
	run_tool "$f/repo" "$f/registry-stale.tsv" "$f/rendered" "$out"
	t_assert_eq "P8 a registry row for a file the repo does not have exits 3" "$EXIT_NOT_CONSERVED" "$RC"
	case "$ERR" in
		*scripts/gone.sh*) t_pass "P8 the message names the stale registry path" ;;
		*) t_fail "P8 the message names the stale registry path" "stderr=$ERR" ;;
	esac
}

# ---------------------------------------------------------------- count: P9 (7.6 rendered count)
case_count() {
	local f="$FIX/count" out
	out="$WORK/out-count-full"
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered-full" "$out"
	t_assert_eq "P9 control: static 2 = rendered 2 exits 0" "$EXIT_OK" "$RC"

	out="$WORK/out-count-short"
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered-short" "$out"
	t_assert_eq "P9 static 2 but rendered 1 exits 3" "$EXIT_NOT_CONSERVED" "$RC"
	case "$ERR" in
		*scripts/install-cond.sh*) t_pass "P9 the message names the installer" ;;
		*) t_fail "P9 the message names the installer" "stderr=$ERR" ;;
	esac
}

# ---------------------------------------------------------------- host: P14 P16 (7.6 periodic, 7.7 host-only)
case_host() {
	local f="$FIX/host" out="$WORK/out-host" cn
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered" "$out"
	t_assert_eq "host: exit 0" "$EXIT_OK" "$RC"
	cn="$out/$OUT_CRON_NOTIFIERS"

	tsv_has "P14 a host-only cron is one unknown row (listed twice in publication.json, one row)" "$cn" '$2=="fx-hostonly" && $6=="unknown:host-only"'
	tsv_has_none "P14 a cron that was rendered is not also host-only" "$cn" '$2=="fx-main" && $6=="unknown:host-only"'
	tsv_has_none "P14 a cron with an installer in the repo is not host-only" "$cn" '$2=="fx-has-installer"'
	t_assert_eq "P14 exactly one host-only row" 1 "$(tsv_count "$cn" '$6=="unknown:host-only"')"
	tsv_has "P16 a periodic registry row is an unknown row" "$cn" '$2=="fx-daily" && $6=="unknown:periodic-script"'
}

# ---------------------------------------------------------------- nomatch: X3 (every regex that can miss has a safe branch)
# One input per place where a pattern may not match; each must end in an unknown row (or a setting / the external list), never a crash or a dropped line.
case_nomatch() {
	local f="$FIX/nomatch" out="$WORK/out-nomatch" cn nn
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered" "$out"
	t_assert_eq "X3 nomatch: exit 0 (no crash, every count conserved)" "$EXIT_OK" "$RC"
	cn="$out/$OUT_CRON_NOTIFIERS"
	nn="$out/$OUT_NOT_NOTIFIERS"
	t_assert_eq "X3 lines conserved: 11 = 1 env + 8 cron + 2 unknown" 11 "$(counts_value "$out" lines)"
	t_assert_eq "X3 unknown lines" 2 "$(counts_value "$out" unknown_lines)"
	tsv_has "X3 a line starting NAME-like but not an env name is unknown:not-a-cron-line" "$cn" '$1=="nomatch:2" && $6=="unknown:not-a-cron-line"'
	tsv_has "X3 a schedule of 4 fields is unknown:not-a-cron-line" "$cn" '$1=="nomatch:3" && $6=="unknown:not-a-cron-line"'
	tsv_has "X3 an env line with an empty value is a setting" "$out/$OUT_ENV_SETTINGS" '$1=="nomatch:1" && $3=="EMPTY"'
	tsv_has "X3 echo that is not a frame is unknown:unlisted-command" "$cn" '$1=="nomatch:4" && $4=="echo" && $6=="unknown:unlisted-command"'
	tsv_has "X3 bash with no path word is unknown:unlisted-command" "$cn" '$1=="nomatch:5" && $4=="bash" && $6=="unknown:unlisted-command"'
	tsv_has "X3 a first word that is not an env name is the command (unlisted)" "$cn" '$1=="nomatch:6" && $4=="=x" && $6=="unknown:unlisted-command"'
	tsv_has "X3 run target that is two variables (no script token, not one variable) is a mark" "$cn" '$1=="nomatch:7" && $6=="unknown:var-path:var-twopart.sh"'
	tsv_has "X3 run target that is a plain word is followed and is external" "$nn" '$1=="nomatch:8"'
	tsv_has "X3 run word with an empty target is external, no crash" "$nn" '$1=="nomatch:9"'
	tsv_has "X3 run token whose name is a variable (\${NAME}.sh) is a mark, not a miss" "$cn" '$1=="nomatch:11" && $6=="unknown:var-path:tok-var.sh"'
	tsv_has "X3 head variable whose assignment holds no script is a mark" "$cn" '$1=="nomatch:10" && $6=="unknown:var-path:assigned-nothing.sh"'
}

# ---------------------------------------------------------------- gaps: the 7.2 / 7.3 / 7.4 rows no other case reads (A1-A5 of the review)
# One made-up installer (fixtures/gaps), seven lines, each there for one row of the tables.
case_gaps() {
	local f="$FIX/gaps" out="$WORK/out-gaps" cn nn
	run_tool "$f/repo" "$f/registry.tsv" "$f/rendered" "$out"
	t_assert_eq "gaps: exit 0" "$EXIT_OK" "$RC"
	cn="$out/$OUT_CRON_NOTIFIERS"
	nn="$out/$OUT_NOT_NOTIFIERS"

	# 7.4 the same name under scripts/ and bin/ is two scripts: both are reached, one row each
	tsv_has "7.4 dup.sh under scripts/ is reached" "$cn" '$1=="gaps:1" && $5=="scripts/dup.sh"'
	tsv_has "7.4 dup.sh under bin/ is reached too" "$cn" '$1=="gaps:1" && $5=="bin/dup.sh"'
	t_assert_eq "7.4 two rows for the one line" 2 "$(tsv_count "$cn" '$1=="gaps:1"')"

	# 7.2 python3 runs a script like bash does
	tsv_has "7.2 python3 scripts/x.py is an entry" "$cn" '$1=="gaps:2" && $5=="scripts/x.py" && $6=="cron:x.py(i)"'
	tsv_has_none "7.2 python3 is not an unlisted command" "$cn" '$1=="gaps:2" && $6 ~ /^unknown:/'

	# 7.3 an env value that names a script the repo does not have is unknown, not a setting
	tsv_has "7.3 an env value .sh not in the repo is unknown:not-in-repo" "$cn" '$1=="gaps:3" && $6=="unknown:not-in-repo"'
	t_assert_eq "7.3 and it is not kept as a setting" 0 "$(tsv_count "$out/$OUT_ENV_SETTINGS" '$1=="gaps:3"')"
	tsv_has "7.3 the command of that line is still an entry" "$nn" '$1=="gaps:3" && $4 ~ /scripts\/helper.sh$/'

	# 7.2 logger is harmless only as the last segment after a pipe (a closed list: anything else is unknown)
	tsv_has "7.2 a logger on its own is unknown:unlisted-command" "$cn" '$1=="gaps:4" && $4=="logger" && $6=="unknown:unlisted-command"'
	tsv_has "7.2 a logger after a pipe with more after it is unknown:unlisted-command" "$cn" '$1=="gaps:5" && $4=="logger" && $6=="unknown:unlisted-command"'
	tsv_has "7.2 the command before that pipe is still an entry" "$nn" '$1=="gaps:5" && $4 ~ /scripts\/helper.sh$/'

	# 7.2 an empty space between separators ({ }) is no segment
	tsv_has_none "7.2 { } leaves no row" "$cn" '$1=="gaps:6"'
	tsv_has "7.2 the cd and the script of that line are the only segments" "$nn" '$1=="gaps:6" && $4 ~ /scripts\/helper.sh$/'
	tsv_has_none "7.2 a { } after a last logger does not make that logger a non-last segment (no row)" "$cn" '$1=="gaps:7"'
	tsv_has "7.2 and the command before that logger is an entry" "$nn" '$1=="gaps:7" && $4 ~ /scripts\/helper.sh$/'
	t_assert_eq "7.2 segments in all: 11 (1 + 1 + 1 + 1 + 3 + 2 + 2)" 11 "$(counts_value "$out" segments)"
	t_assert_eq "7.2 segments: 3 harmless 6 entry 2 unknown" "3:6:2" "$(counts_value "$out" harmless):$(counts_value "$out" entry):$(counts_value "$out" unknown_segments)"
}

# ---------------------------------------------------------------- conservation: the two checks refuse a count that does not add up (7.1 / 7.2, exit 3)
# conservation_probe.py loads the tool, calls both checks with counts that do and do not add up, and runs the tool once with one line
# and once with one segment counted more than the exits hold.
case_conservation() {
	local probe="$HERE/conservation_probe.py" f="$FIX/gaps" got
	got="$(python3 -I "$probe" "$TOOL" "$f/repo" "$f/registry.tsv" "$f/rendered" "$WORK/out-conservation" 2>&1)"
	t_assert_eq "7.1 conservation: counts that add up give no problem" "0:0" "$(printf '%s\n' "$got" | sed -n 's/^line_ok=//p'):$(printf '%s\n' "$got" | sed -n 's/^segment_ok=//p')"
	t_assert_eq "7.1 line conservation: a count that does not add up is a problem" 1 "$(printf '%s\n' "$got" | sed -n 's/^line_bad=//p')"
	t_assert_eq "7.2 segment conservation: a count that does not add up is a problem" 1 "$(printf '%s\n' "$got" | sed -n 's/^segment_bad=//p')"
	t_assert_eq "7.1 control: the tool on the made-up repo exits 0" 0 "$(printf '%s\n' "$got" | sed -n 's/^run_clean_rc=//p')"
	t_assert_eq "7.1 one line counted more than the exits hold: exit 3, said as a line problem" "3:line" "$(printf '%s\n' "$got" | sed -n 's/^run_extra_line_rc=//p'):$(printf '%s\n' "$got" | sed -n 's/^run_extra_line_msg=//p')"
	t_assert_eq "7.2 one segment counted more than the exits hold: exit 3, said as a segment problem" "3:segment" "$(printf '%s\n' "$got" | sed -n 's/^run_extra_segment_rc=//p'):$(printf '%s\n' "$got" | sed -n 's/^run_extra_segment_msg=//p')"
}

# ---------------------------------------------------------------- inputs: X1 (7.8) and a render failure
case_inputs() {
	local f="$FIX/lines" c
	run_tool "$WORK/no-such-repo" "$f/registry.tsv" "$f/rendered" "$WORK/out-x1a"
	assert_input_error "X1 repo missing exits 2"
	run_tool "$f/repo" "$WORK/no-such-registry.tsv" "$f/rendered" "$WORK/out-x1b"
	assert_input_error "X1 registry missing exits 2"
	run_tool "$f/repo" "$f/registry.tsv" "$WORK/no-such-rendered" "$WORK/out-x1c"
	assert_input_error "X1 rendered dir missing exits 2"

	c="$(fixture_copy lines bad-registry-header)"
	sed -i.bak '1s/^path/route/' "$c/registry.tsv" && rm -f "$c/registry.tsv.bak"
	run_tool "$c/repo" "$c/registry.tsv" "$c/rendered" "$WORK/out-x1d"
	assert_input_error "X1 a registry with another header exits 2"

	c="$(fixture_copy lines short-rendered-row)"
	printf 'scripts/install-lines.sh\tlines\n' >> "$c/rendered/rendered.tsv"
	run_tool "$c/repo" "$c/registry.tsv" "$c/rendered" "$WORK/out-x1e"
	assert_input_error "X1 a rendered.tsv row with the wrong column count exits 2"

	c="$(fixture_copy lines missing-cron-file)"
	rm -f "$c/rendered/lines.cron"
	run_tool "$c/repo" "$c/registry.tsv" "$c/rendered" "$WORK/out-x1f"
	assert_input_error "X1 a rendered.tsv row whose file is missing exits 2"

	c="$(fixture_copy lines bad-cron-kind)"
	awk -F'\t' -v OFS='\t' 'NR > 1 { $3 = "cron-x" } { print }' "$c/rendered/rendered.tsv" > "$c/rendered/rendered.tsv.new" && mv "$c/rendered/rendered.tsv.new" "$c/rendered/rendered.tsv"
	run_tool "$c/repo" "$c/registry.tsv" "$c/rendered" "$WORK/out-x1g"
	assert_input_error "X1 an unknown cron_kind exits 2"

	c="$(fixture_copy lines nothing-rendered)"
	head -1 "$c/rendered/rendered.tsv" > "$c/rendered/rendered.tsv.new" && mv "$c/rendered/rendered.tsv.new" "$c/rendered/rendered.tsv"
	run_tool "$c/repo" "$c/registry.tsv" "$c/rendered" "$WORK/out-render"
	t_assert_eq "render: a registered generator with no rendered row exits 4" "$EXIT_RENDER_FAILED" "$RC"
}

# ---------------------------------------------------------------- render: P3 P4 (made-up installers rendered by cron_render_all, then the tool)
case_render_fixtures() {
	local f="$FIX/render" out="$WORK/out-render-fx" cn
	render_into "$f/repo" "$f/registry.tsv" "$WORK/rendered-render-fx"
	t_assert_eq "P3 P4 the made-up installers render (exit 0, nothing on stderr)" "0:" "$RENDER_RC:$RENDER_ERR"
	run_tool "$f/repo" "$f/registry.tsv" "$WORK/rendered-render-fx" "$out"
	t_assert_eq "P3 P4 the tool takes the rendered files (exit 0)" "$EXIT_OK" "$RC"
	cn="$out/$OUT_CRON_NOTIFIERS"

	# P3 type A: a line whose schedule, user and script path are variables is read after rendering and reaches the script
	tsv_has "P3 install-x (schedule, user and script path are variables) reaches scripts/cycle-x.sh" "$cn" '$2=="metal-x" && $5=="scripts/cycle-x.sh" && $6=="cron:cycle-x.sh(i)" && $7=="transition"'
	tsv_has "P3 install-y (a script path variable) reaches scripts/cycle-x.sh" "$cn" '$2=="metal-y" && $5=="scripts/cycle-x.sh" && $6=="cron:cycle-x.sh(i)" && $7=="transition"'
	tsv_has_none "P3 no row of the type A crons keeps a variable path" "$cn" '($2=="metal-x" || $2=="metal-y") && $4 ~ /[$]/'

	# P4 type A2: the failure notice at the end of a line is a frame, not an entry
	tsv_has "P4 metal-a (nothing but cd and the failure notice) is unknown:no-entry" "$cn" '$2=="metal-a" && $6=="unknown:no-entry"'
	tsv_has "P4 metal-b (a script run by a variable path, no bash) reaches scripts/x.sh" "$cn" '$2=="metal-b" && $5=="scripts/x.sh" && $6=="cron:x.sh(i)" && $7=="daily"'
	tsv_has_none "P4 the failure notice is no entry of metal-a or metal-b" "$cn" '($2=="metal-a" || $2=="metal-b") && $4 ~ /notify-cron-rc.sh/'
	t_assert_eq "P3 P4 four rendered lines, four cron rows plus the all-crons row" 5 "$(counts_value "$out" rows)"
}

# ---------------------------------------------------------------- real: P11 P12 (the real repo rendered by cron_render_all, then the tool)
case_real_repo() {
	local out="$WORK/out-real" rendered="$WORK/rendered-real" index name file cond want key got
	render_into "$REPO_ROOT" "$CRON_REGISTRY_PATH" "$rendered"
	t_assert_eq "P11 the real registry renders (exit 0, nothing on stderr)" "0:" "$RENDER_RC:$RENDER_ERR"
	run_tool "$REPO_ROOT" "$CRON_REGISTRY_PATH" "$rendered" "$out"
	t_assert_eq "P11 the tool ends 0 on the real repo, nothing on stderr (R4: the rendered count is not 3)" "0:" "$RC:$ERR"
	for key in $P11_COUNTS; do
		t_assert_eq "P11 counts.txt ${key%%=*}" "${key#*=}" "$(counts_value "$out" "${key%%=*}")"
	done
	for ((index = 0; index < ${#P11_ROWS[@]}; index += 4)); do
		name="${P11_ROWS[index]}"; file="${P11_ROWS[index + 1]}"; cond="${P11_ROWS[index + 2]}"; want="${P11_ROWS[index + 3]}"
		case "$file" in
			rows) file="$out/$OUT_CRON_NOTIFIERS" ;;
			not) file="$out/$OUT_NOT_NOTIFIERS" ;;
			env) file="$out/$OUT_ENV_SETTINGS" ;;
		esac
		t_assert_eq "$name" "$want" "$(tsv_count "$file" "$cond")"
	done

	# P12 the document's table is the tool's output
	if [ -n "${CRON_NOTIFIERS_PRINT_DOC:-}" ]; then
		doc_expected_block "$out/$OUT_CRON_NOTIFIERS"
		exit 0
	fi
	got="$(doc_actual_block "$DOC")"
	if [ -z "$got" ]; then
		t_fail "P12 the document holds the block between $DOC_BEGIN and $DOC_END" "markers not found in $DOC"
	else
		t_assert_eq "P12 the document's table is the tool's output (print it with CRON_NOTIFIERS_PRINT_DOC=1)" "$(doc_expected_block "$out/$OUT_CRON_NOTIFIERS")" "$got"
	fi
}

case_lines
case_walk
case_registry
case_count
case_host
case_nomatch
case_gaps
case_conservation
case_inputs
case_render_fixtures
case_real_repo

t_summary cron-notifiers
