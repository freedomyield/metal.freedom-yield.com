#!/usr/bin/env bash
# test-cron-render.sh — the properties of tests/lib/cron-render.sh and its registry tests/lib/cron-generators.tsv
# (spec docs/superpowers/specs/2026-12-03-cron-entry-conservation-design.md 7.6, 8 P13; lane E-D1a).
#
#   P13  the lint suite gives the same result after its renders moved into the lib (same PASS count, same files linted)
#   R1   a generator that cannot be rendered ends cron_render_all with 4 (never skipped silently)
#   R2   nothing is written outside the out dir: not into $HOME, not into this checkout
#   R3   every registry row has the right shape (8 columns, 4 kinds, 3 render words or -, a mention needs a reason)
#   R4   per generator: rendered cron lines = schedule-shaped lines in the installer (spec P9; the Python tool of the
#        cron-notifier suite holds the same check — whether the two become one is decided in the D1c step)
#
# CHAIN: none. No network, no broadcast, no host. Every write goes under one temp dir.
#
# Usage: bash tests/cron-generators-lint/test-cron-render.sh        Exit: 0 all PASS / 1 any FAIL

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/cron-render.sh
. "$REPO_ROOT/tests/lib/cron-render.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$@"; }

TMP_PARENT="${TMPDIR:-/tmp}"
T="$(mktemp -d "${TMP_PARENT%/}/cron-render-test.XXXXXX")" && [ -n "$T" ] || { echo "FATAL: no temp dir" >&2; exit 1; }
trap 'rm -rf "${T:?}"' EXIT

# R2: a snapshot of this checkout's working tree (untracked and ignored files included) before ANY render in this run,
# compared at the very end: a render that leaks a file into the checkout is found whichever call of it did it.
tree_state() { git -C "$REPO_ROOT" status --short --ignored | LC_ALL=C sort | shasum -a 256 | cut -c1-16; }
TREE_AT_START="$(tree_state)"

# --- the one table of P13: what the lint suite printed before its renders moved into the lib (51 PASS lines, 13 files linted)
LINT_SUITE_PASS_COUNT=51
LINT_FILES_EXPECTED='vps-bootstrap.sh:metal-server-status
vps-bootstrap.sh:metal-node-info
vps-bootstrap.sh:metal-daily-status
vps-bootstrap.sh:metal-anomalies
install-watch-cron.sh
install-anchor-watch-alert-only.sh
install-metal-host-drift-cron.sh
install-metal-host-advance-cron.sh
install-metal-identity-pins-cron.sh
install-metal-pulsevm-watch-cron.sh
install-reward-tracker-cron.sh
install-anomalies-web-origin-env.sh (on vps-bootstrap.sh:metal-anomalies)
install-metal-anchor-publish-health-cron.sh'
LINT_FILE_COUNT=13

TAB=$'\t'
REGISTRY_HEADER="path${TAB}kind${TAB}cron_name${TAB}cron_kind${TAB}render${TAB}render_values${TAB}lint${TAB}reason"

# write_registry <file> <row>... — a registry with the header and the given rows ('|' stands for TAB).
write_registry() {
	local f="$1"; shift
	{ printf '%s\n' "$REGISTRY_HEADER"; local row; for row in "$@"; do printf '%s\n' "${row//|/$TAB}"; done; } > "$f"
}

# --- R4's check: schedule-shaped lines in an installer's source vs schedule lines in what it rendered (per installer path).
# Source form (spec 7.6 (a)): 5 fields / an @word, optionally after NAME=", or a ${..CRON..}/${..SCHEDULE..} word followed by a space.
CRON_AT_WORDS='reboot|yearly|annually|monthly|weekly|daily|midnight|hourly'
count_source_schedule_lines() {
	awk -v at_words="$CRON_AT_WORDS" '
	/^[[:space:]]*#/ {next}
	/^[[:space:]]*([A-Za-z_]+=")?[0-9*]+[0-9*\/,-]*[[:space:]]+[0-9*\/,-]+[[:space:]]+[0-9*\/,-]+[[:space:]]+[0-9*\/,A-Za-z-]+[[:space:]]+[0-9*\/,A-Za-z-]+[[:space:]]/ {n++; next}
	$0 ~ ("^[[:space:]]*([A-Za-z_]+=\")?@(" at_words ")[[:space:]]") {n++; next}
	/^[[:space:]]*([A-Za-z_]+=")?\$\{[A-Za-z_]*(CRON|SCHEDULE)[A-Za-z_]*\}[[:space:]]/ {n++; next}
	END {print n+0}' "$1"
}
count_rendered_schedule_lines() {
	awk -v at_words="$CRON_AT_WORDS" '
	/^[[:space:]]*#/ {next}
	/^[[:space:]]*[0-9*]+[0-9*\/,-]*[[:space:]]+[0-9*\/,-]+[[:space:]]+[0-9*\/,-]+[[:space:]]+[0-9*\/,A-Za-z-]+[[:space:]]+[0-9*\/,A-Za-z-]+[[:space:]]/ {n++; next}
	$0 ~ ("^[[:space:]]*@(" at_words ")[[:space:]]") {n++; next}
	END {print n+0}' "$1"
}
# r4_mismatches <repo root> <registry> <rendered dir> — a line per installer whose counts differ; rc 1 when any.
r4_mismatches() {
	local repo_root="$1" registry="$2" rendered_dir="$3" path source_count rendered_count name bad=0 found
	while IFS= read -r path; do
		source_count="$(count_source_schedule_lines "$repo_root/$path")"
		rendered_count=0; found=0
		while IFS=$'\t' read -r reg_path reg_kind name _; do
			[ "$reg_path" = "$path" ] && [ "$reg_kind" = generator ] || continue
			[ -f "$rendered_dir/${name}.cron" ] || continue
			found=1
			rendered_count=$((rendered_count + $(count_rendered_schedule_lines "$rendered_dir/${name}.cron")))
		done < <(tail -n +2 "$registry")
		if [ "$found" = 0 ] || [ "$source_count" != "$rendered_count" ]; then
			echo "${path}: source lines=${source_count} rendered lines=${rendered_count}"; bad=1
		fi
	done < <(tail -n +2 "$registry" | awk -F'\t' '$2=="generator"{print $1}' | sort -u)
	return "$bad"
}

# =============================================================================
# P13: the lint suite, run for real, gives the same result as before the move
# =============================================================================
LINT_OUT="$T/lint-suite.out"
mkdir -p "$T/lint-tmp"
TMPDIR="$T/lint-tmp" bash "$REPO_ROOT/tests/cron-generators-lint/test-cron-generators-lint.sh" > "$LINT_OUT" 2>"$T/lint-suite.err"
LINT_RC=$?
LINT_SUMMARY="$(tail -n 1 "$LINT_OUT")"
[ "$LINT_RC" -eq 0 ] && [ "$LINT_SUMMARY" = "test-cron-generators-lint summary: PASS=${LINT_SUITE_PASS_COUNT} FAIL=0" ] \
	&& ok "P13: the lint suite ends with PASS=${LINT_SUITE_PASS_COUNT} FAIL=0, as before the move" \
	|| bad "P13: the lint suite ends with PASS=${LINT_SUITE_PASS_COUNT} FAIL=0 (rc=${LINT_RC}, summary: ${LINT_SUMMARY})"
LINT_LINES_FOUND="$(grep -c '^PASS  lint: ' "$LINT_OUT" || true)"
[ "$LINT_LINES_FOUND" = "$LINT_FILE_COUNT" ] \
	&& ok "P13: ${LINT_FILE_COUNT} files are linted" \
	|| bad "P13: ${LINT_FILE_COUNT} files are linted (found ${LINT_LINES_FOUND})"
MISSING_LABELS=''
while IFS= read -r label; do
	grep -qxF "PASS  lint: ${label} passes check-cron-file.sh (exit 0)" "$LINT_OUT" || MISSING_LABELS="${MISSING_LABELS} [${label}]"
done <<< "$LINT_FILES_EXPECTED"
[ -z "$MISSING_LABELS" ] \
	&& ok "P13: the linted files are the same 13 names as before" \
	|| bad "P13: the linted files are the same 13 names as before (missing:${MISSING_LABELS})"

# =============================================================================
# the real registry: shape (R3), render (R1's ok side), counts (R4)
# =============================================================================
SHAPE_OUT="$(cron_registry_check_shape "$CRON_REGISTRY_PATH")"
SHAPE_RC=$?
[ "$SHAPE_RC" -eq 0 ] && ok "R3: the real registry has the right shape" || bad "R3: the real registry has the right shape" "$SHAPE_OUT"

REAL_OUT="$T/real"
cron_render_all "$REAL_OUT" 2>"$T/real.err"
REAL_RC=$?
[ "$REAL_RC" -eq 0 ] && ok "R1: the real registry renders with exit 0" || bad "R1: the real registry renders with exit 0 (rc=${REAL_RC}: $(cat "$T/real.err"))"
WANT_RENDERED="$(tail -n +2 "$CRON_REGISTRY_PATH" | awk -F'\t' '($2=="generator"||$2=="editor") && $5!="-"{n++} END{print n+0}')"
GOT_RENDERED="$(tail -n +2 "$REAL_OUT/$CRON_RENDERED_TSV_NAME" | wc -l | tr -d ' ')"
[ "$WANT_RENDERED" = "$GOT_RENDERED" ] && [ "$GOT_RENDERED" -gt 0 ] \
	&& ok "rendered.tsv has one row per rendered registry row (${GOT_RENDERED})" \
	|| bad "rendered.tsv has one row per rendered registry row (want ${WANT_RENDERED}, got ${GOT_RENDERED})"
[ "$(head -n 1 "$REAL_OUT/$CRON_RENDERED_TSV_NAME")" = "generator${TAB}cron_name${TAB}cron_kind${TAB}file" ] \
	&& ok "rendered.tsv header is generator, cron_name, cron_kind, file" \
	|| bad "rendered.tsv header is generator, cron_name, cron_kind, file"
EMPTY_FILES=0
while IFS=$'\t' read -r _ _ _ rendered_file; do
	[ -s "$REAL_OUT/$rendered_file" ] || EMPTY_FILES=$((EMPTY_FILES + 1))
done < <(tail -n +2 "$REAL_OUT/$CRON_RENDERED_TSV_NAME")
[ "$EMPTY_FILES" -eq 0 ] && ok "every file named in rendered.tsv exists and is not empty" || bad "every file named in rendered.tsv exists and is not empty (${EMPTY_FILES} not)"

R4_OUT="$(r4_mismatches "$REPO_ROOT" "$CRON_REGISTRY_PATH" "$REAL_OUT")"
R4_RC=$?
[ "$R4_RC" -eq 0 ] && ok "R4: for every real generator, rendered cron lines = schedule-shaped lines in the installer" || bad "R4: for every real generator, rendered cron lines = schedule-shaped lines in the installer" "$R4_OUT"

# =============================================================================
# R1: a generator that cannot be rendered ends with 4
# =============================================================================
R1_REPO="$T/r1repo"; mkdir -p "$R1_REPO/scripts"
printf '#!/usr/bin/env bash\ntrue\n' > "$R1_REPO/scripts/install-real.sh"
run_with_registry() { # <name> <repo root> <registry> -> sets W_RC, W_ERR; render goes to $T/w-<name>
	W_ERR="$T/w-$1.err"
	( CRON_RENDER_REPO_ROOT="$2"; CRON_REGISTRY_PATH="$3"; cron_render_all "$T/w-$1" ) 2>"$W_ERR" >/dev/null
	W_RC=$?
}
write_registry "$T/r1-missing.tsv" "scripts/install-gone.sh|generator|metal-gone|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-"
run_with_registry missing "$R1_REPO" "$T/r1-missing.tsv"
[ "$W_RC" -eq 4 ] && grep -q 'scripts/install-gone.sh' "$W_ERR" \
	&& ok "R1: an installer that does not exist ends with 4 and the path is named" \
	|| bad "R1: an installer that does not exist ends with 4 and the path is named (rc=${W_RC}: $(cat "$W_ERR"))"
write_registry "$T/r1-word.tsv" "scripts/install-real.sh|generator|metal-real|cron-d|bogus-word|FYD_CRON_TARGET=@OUT@|full|-"
run_with_registry word "$R1_REPO" "$T/r1-word.tsv"
[ "$W_RC" -eq 4 ] && ok "R1: a render word outside the three ends with 4" || bad "R1: a render word outside the three ends with 4 (rc=${W_RC})"
write_registry "$T/r1-dash.tsv" "scripts/install-real.sh|generator|metal-real|cron-d|-|-|none|no way to render it"
run_with_registry dash "$R1_REPO" "$T/r1-dash.tsv"
[ "$W_RC" -eq 4 ] && ok "R1: a generator row with no render word ends with 4" || bad "R1: a generator row with no render word ends with 4 (rc=${W_RC})"
write_registry "$T/r1-nothing.tsv" "scripts/install-real.sh|generator|metal-real|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-"
run_with_registry nothing "$R1_REPO" "$T/r1-nothing.tsv"
[ "$W_RC" -eq 4 ] && ok "R1: an installer that renders nothing ends with 4" || bad "R1: an installer that renders nothing ends with 4 (rc=${W_RC})"

# =============================================================================
# R2: nothing is written outside the out dir (fake $HOME, this checkout)
# =============================================================================
FAKE_HOME="$T/fake-home"; mkdir -p "$FAKE_HOME"
home_state() { find "$FAKE_HOME" -print | LC_ALL=C sort | shasum -a 256 | cut -c1-16; }
HOME_BEFORE="$(home_state)"
( HOME="$FAKE_HOME"; cron_render_all "$T/r2-out" ) >/dev/null 2>&1
R2_RC=$?
HOME_AFTER="$(home_state)"
[ "$R2_RC" -eq 0 ] && [ -s "$T/r2-out/$CRON_RENDERED_TSV_NAME" ] \
	&& ok "R2: the render under a fake HOME worked (so the checks below mean something)" \
	|| bad "R2: the render under a fake HOME worked (rc=${R2_RC})"
[ "$HOME_BEFORE" = "$HOME_AFTER" ] \
	&& ok "R2: the fake HOME is unchanged after the render" \
	|| bad "R2: the fake HOME is unchanged after the render"

# =============================================================================
# R3: a row of the wrong shape is found
# =============================================================================
GOOD_ROW='scripts/install-real.sh|generator|metal-real|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-'
shape_fails() { # <label> <row> — the table made of this one row must be refused, with at least one line saying why
	local out
	write_registry "$T/r3.tsv" "$2"
	out="$(cron_registry_check_shape "$T/r3.tsv")"
	if [ $? -ne 0 ] && [ -n "$out" ]; then ok "R3: ${1} is refused"; else bad "R3: ${1} is refused"; fi
}
write_registry "$T/r3-good.tsv" "$GOOD_ROW"
cron_registry_check_shape "$T/r3-good.tsv" >/dev/null \
	&& ok "R3: a well-formed row is accepted" || bad "R3: a well-formed row is accepted"
shape_fails "a row with 7 columns" 'scripts/install-real.sh|generator|metal-real|cron-d|override|FYD_CRON_TARGET=@OUT@|full'
shape_fails "a row with 9 columns" "${GOOD_ROW}|extra"
shape_fails "a row whose last column is empty (no - for no value)" 'scripts/install-real.sh|generator|metal-real|cron-d|override|FYD_CRON_TARGET=@OUT@|full|'
shape_fails "a kind outside the four" 'scripts/install-real.sh|installer|metal-real|cron-d|override|-|full|-'
shape_fails "a render word outside the three" 'scripts/install-real.sh|generator|metal-real|cron-d|bogus-word|-|full|-'
shape_fails "a rendered row without a cron_kind" 'scripts/install-real.sh|generator|metal-real|-|override|-|full|-'
shape_fails "a mention row without a reason" 'scripts/check-cron-file.sh|mention|-|-|-|-|none|-'
shape_fails "a lint value outside full and none" 'scripts/install-real.sh|generator|metal-real|cron-d|override|-|maybe|-'
shape_fails "lint=none without a reason" 'scripts/install-real.sh|generator|metal-real|cron-d|override|-|none|-'
( CRON_REGISTRY_PATH="$T/r3.tsv"; cron_render_all "$T/r3-render" ) >/dev/null 2>&1
[ $? -eq 4 ] && ok "R3: cron_render_all refuses a registry of the wrong shape with 4" || bad "R3: cron_render_all refuses a registry of the wrong shape with 4"

# =============================================================================
# R4: an installer whose rendered line count differs from its source is found (and the same installer, fully rendered, is not)
# =============================================================================
R4_REPO="$T/r4repo"; mkdir -p "$R4_REPO/scripts"
cat > "$R4_REPO/scripts/install-conditional.sh" <<'EOF'
#!/usr/bin/env bash
# A made-up installer: the second job line is written only when WITH_SECOND is set.
{
	cat <<CRON
SHELL=/bin/bash
PATH=/usr/bin:/bin
*/5 * * * * cronuser bash /srv/first.sh
CRON
	if [ -n "${WITH_SECOND:-}" ]; then
		cat <<CRON
*/10 * * * * cronuser bash /srv/second.sh
CRON
	fi
} > "$FYD_CRON_TARGET"
EOF
write_registry "$T/r4-short.tsv" "scripts/install-conditional.sh|generator|metal-conditional|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-"
run_with_registry r4short "$R4_REPO" "$T/r4-short.tsv"
r4_mismatches "$R4_REPO" "$T/r4-short.tsv" "$T/w-r4short" >/dev/null
R4_SHORT_RC=$?
[ "$W_RC" -eq 0 ] && [ "$R4_SHORT_RC" -ne 0 ] \
	&& ok "R4: a line that is not rendered (condition false) is found as a count mismatch" \
	|| bad "R4: a line that is not rendered (condition false) is found as a count mismatch"
write_registry "$T/r4-full.tsv" "scripts/install-conditional.sh|generator|metal-conditional|cron-d|override|FYD_CRON_TARGET=@OUT@;WITH_SECOND=1|full|-"
run_with_registry r4full "$R4_REPO" "$T/r4-full.tsv"
R4_FULL_OUT="$(r4_mismatches "$R4_REPO" "$T/r4-full.tsv" "$T/w-r4full")"
[ "$W_RC" -eq 0 ] && [ -z "$R4_FULL_OUT" ] \
	&& ok "R4: the same installer with every branch rendered matches" \
	|| bad "R4: the same installer with every branch rendered matches (${R4_FULL_OUT})"

# =============================================================================
# R2, last: the checkout's working tree is what it was before any render of this run
# =============================================================================
[ "$TREE_AT_START" = "$(tree_state)" ] \
	&& ok "R2: the checkout's working tree is unchanged after every render of this run (git status, ignored files included)" \
	|| bad "R2: the checkout's working tree is unchanged after every render of this run"

t_summary cron-render
