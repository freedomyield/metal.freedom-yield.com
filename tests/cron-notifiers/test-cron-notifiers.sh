#!/usr/bin/env bash
# test-cron-notifiers.sh — tests for tests/cron-notifiers/list_cron_notifiers.py
# (spec: docs/superpowers/specs/2026-12-03-cron-entry-conservation-design.md, chapters 7-9).
#
# This file holds the cases that use only the small made-up repos under tests/cron-notifiers/fixtures/
# (properties P1 P2 P5 P6 P7 P8 P9 P10 P14 P15 P16, the input / render failures X1 X2, and X3: a pattern that does not match ends safe).
# One function per case group (case_*), so that the cases that need the real repo (P3 P4 P11 P12 P13) can be added
# later as more case_* functions without touching these.
#
# CHAIN: none — reads fixtures, writes only into one temp dir. Never touches /etc/cron.d, a crontab or a host.
#
# Usage:  bash tests/cron-notifiers/test-cron-notifiers.sh
# The tool under test is CRON_NOTIFIERS_TOOL when set (the mutant runner points it at a mutated copy), else the real one.

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
TOOL="${CRON_NOTIFIERS_TOOL:-$HERE/list_cron_notifiers.py}"
FIX="$HERE/fixtures"

# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"

readonly OUT_CRON_NOTIFIERS="cron-notifiers.tsv"
readonly OUT_NOT_NOTIFIERS="not-cron-notifiers.tsv"
readonly OUT_ENV_SETTINGS="env-settings.tsv"
readonly OUT_COUNTS="counts.txt"
readonly EXIT_OK=0 EXIT_INPUT_MISSING=2 EXIT_NOT_CONSERVED=3 EXIT_RENDER_FAILED=4

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cron-notifiers-test.XXXXXX")"
if [ -z "$WORK" ] || [ ! -d "$WORK" ]; then
	echo "FATAL: could not make a temp dir" >&2
	exit 1
fi
teardown() { rm -rf "$WORK"; }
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

case_lines
case_walk
case_registry
case_count
case_host
case_nomatch
case_inputs

t_summary cron-notifiers
