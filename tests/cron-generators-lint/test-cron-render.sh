#!/usr/bin/env bash
# test-cron-render.sh — the properties of tests/lib/cron-render.sh and its registry tests/lib/cron-generators.tsv
# (spec docs/superpowers/specs/2026-12-03-cron-entry-conservation-design.md 7.6, 8 P13; lane E-D1a).
#
#   P13  the lint suite gives the same result after its renders moved into the lib (same PASS count, same files linted)
#   R1   a generator that cannot be rendered ends cron_render_all with 4 (never skipped silently)
#   R2   nothing is written outside the out dir: not into $HOME, not into this checkout
#   R3   every registry row has the right shape (8 columns, 4 kinds, 3 render words or -, a mention needs a reason)
#   R4   the real registry, rendered, passes the rendered-count check of the cron-notifier tool (exit is not 3). That check
#        (check_rendered_count in tests/cron-notifiers/list_cron_notifiers.py, case P9 of its suite) is the only copy of it
#   E1   an `editor` row is laid over the file of the generator it edits (same cron name, one file, one row in rendered.tsv);
#        an editor whose generator was not rendered ends with 4
#   C1   a `heredoc` installer whose cron text is cut with `<<CRON` is read only as `read -r -d '' <var> <<CRON`; a
#        `cat > /etc/cron.d/<name> <<CRON` marker line is never run (the render ends with 4 / is left out of the script)
#   C2   no render script of the real registry (.work/<name>/heredoc-render.sh) holds a line that writes to /etc/cron* or a crontab
#   C4   a heredoc row whose render_values is `-` (no value) renders; no `-=...` assignment is made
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

# shellcheck source=tests/lib/tmpdir-guard.sh
. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
T="$(tg_make_tmpdir cron-render-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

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
WANT_RENDERED="$(tail -n +2 "$CRON_REGISTRY_PATH" | awk -F'\t' '$2=="generator" && $5!="-"{n++} END{print n+0}')"
GOT_RENDERED="$(tail -n +2 "$REAL_OUT/$CRON_RENDERED_TSV_NAME" | wc -l | tr -d ' ')"
[ "$WANT_RENDERED" = "$GOT_RENDERED" ] && [ "$GOT_RENDERED" -gt 0 ] \
	&& ok "rendered.tsv has one row per rendered generator row (${GOT_RENDERED}; an editor adds none)" \
	|| bad "rendered.tsv has one row per rendered generator row (want ${WANT_RENDERED}, got ${GOT_RENDERED})"
[ "$(head -n 1 "$REAL_OUT/$CRON_RENDERED_TSV_NAME")" = "generator${TAB}cron_name${TAB}cron_kind${TAB}file" ] \
	&& ok "rendered.tsv header is generator, cron_name, cron_kind, file" \
	|| bad "rendered.tsv header is generator, cron_name, cron_kind, file"
EMPTY_FILES=0
while IFS=$'\t' read -r _ _ _ rendered_file; do
	[ -s "$REAL_OUT/$rendered_file" ] || EMPTY_FILES=$((EMPTY_FILES + 1))
done < <(tail -n +2 "$REAL_OUT/$CRON_RENDERED_TSV_NAME")
[ "$EMPTY_FILES" -eq 0 ] && ok "every file named in rendered.tsv exists and is not empty" || bad "every file named in rendered.tsv exists and is not empty (${EMPTY_FILES} not)"

CRON_NOTIFIERS_TOOL="$REPO_ROOT/tests/cron-notifiers/list_cron_notifiers.py"
R4_ERR="$(python3 "$CRON_NOTIFIERS_TOOL" --repo "$REPO_ROOT" --registry "$CRON_REGISTRY_PATH" --rendered "$REAL_OUT" --out "$T/r4-out" 2>&1 >/dev/null)"
R4_RC=$?
[ "$R4_RC" -eq 0 ] \
	&& ok "R4: the real registry, rendered, passes the rendered-count check of the notifier tool (exit 0; 3 would be a count mismatch)" \
	|| bad "R4: the real registry, rendered, passes the rendered-count check of the notifier tool (rc=${R4_RC}: ${R4_ERR})"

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
# E1: an editor is laid over the file of the generator it edits (same name, one file, one rendered.tsv row)
# =============================================================================
EDITOR_TARGET='metal-anomalies'
EDITOR_ROW_COUNT="$(tail -n +2 "$CRON_REGISTRY_PATH" | awk -F'\t' -v n="$EDITOR_TARGET" '$2=="editor" && $3==n{c++} END{print c+0}')"
[ "$EDITOR_ROW_COUNT" -ge 1 ] \
	&& ok "E1: the real registry has an editor row that names ${EDITOR_TARGET} (so the checks below mean something)" \
	|| bad "E1: the real registry has an editor row that names ${EDITOR_TARGET}"
ROWS_OF_TARGET="$(awk -F'\t' -v n="$EDITOR_TARGET" 'NR>1 && $2==n{c++} END{print c+0}' "$REAL_OUT/$CRON_RENDERED_TSV_NAME")"
[ "$ROWS_OF_TARGET" = 1 ] \
	&& ok "E1: rendered.tsv has exactly one row for ${EDITOR_TARGET}" \
	|| bad "E1: rendered.tsv has exactly one row for ${EDITOR_TARGET} (found ${ROWS_OF_TARGET})"
EDITOR_INSTALLER_ROWS="$(awk -F'\t' 'NR>1 && $1 ~ /install-anomalies-web-origin-env[.]sh$/{c++} END{print c+0}' "$REAL_OUT/$CRON_RENDERED_TSV_NAME")"
[ "$EDITOR_INSTALLER_ROWS" = 0 ] \
	&& ok "E1: the editor installer has no rendered.tsv row of its own" \
	|| bad "E1: the editor installer has no rendered.tsv row of its own (found ${EDITOR_INSTALLER_ROWS})"
compgen -G "$REAL_OUT/*web-origin*" >/dev/null \
	&& bad "E1: no file of another name is made for the editor (found one with web-origin in its name)" \
	|| ok "E1: no file of another name is made for the editor"
grep -qxF 'WEB_ORIGIN_IP=192.0.2.10' "$REAL_OUT/${EDITOR_TARGET}.cron" \
	&& ok "E1: the editor's line is in ${EDITOR_TARGET}.cron" \
	|| bad "E1: the editor's line is in ${EDITOR_TARGET}.cron"
grep -q 'check-anomalies.sh' "$REAL_OUT/${EDITOR_TARGET}.cron" \
	&& ok "E1: and the generator's own job line is still there" \
	|| bad "E1: and the generator's own job line is still there"

# a made-up pair: a generator that writes two lines, an editor that adds one; and an editor with no generator before it
E1_REPO="$T/e1repo"; mkdir -p "$E1_REPO/scripts"
cat > "$E1_REPO/scripts/install-base.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'SHELL=/bin/bash' '*/5 * * * * cronuser bash /srv/base.sh' > "$FYD_CRON_TARGET"
EOF
cat > "$E1_REPO/scripts/edit-base.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'EDITED=1' >> "$FYD_CRON_TARGET"
EOF
write_registry "$T/e1.tsv" \
	"scripts/install-base.sh|generator|metal-base|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-" \
	"scripts/edit-base.sh|editor|metal-base|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-"
run_with_registry e1 "$E1_REPO" "$T/e1.tsv"
E1_FILE="$T/w-e1/metal-base.cron"
[ "$W_RC" -eq 0 ] && [ "$(wc -l < "$E1_FILE" | tr -d ' ')" = 3 ] && grep -qxF 'EDITED=1' "$E1_FILE" && grep -qF 'base.sh' "$E1_FILE" \
	&& ok "E1: a made-up editor adds its line to the generator's file (3 lines, one file)" \
	|| bad "E1: a made-up editor adds its line to the generator's file (rc=${W_RC}: $(cat "$W_ERR"))"
[ "$(ls "$T/w-e1"/*.cron | wc -l | tr -d ' ')" = 1 ] && [ "$(tail -n +2 "$T/w-e1/$CRON_RENDERED_TSV_NAME" | wc -l | tr -d ' ')" = 1 ] \
	&& ok "E1: the made-up pair makes one file and one rendered.tsv row" \
	|| bad "E1: the made-up pair makes one file and one rendered.tsv row"
write_registry "$T/e1-orphan.tsv" "scripts/edit-base.sh|editor|metal-base|cron-d|override|FYD_CRON_TARGET=@OUT@|full|-"
run_with_registry e1orphan "$E1_REPO" "$T/e1-orphan.tsv"
[ "$W_RC" -eq 4 ] && grep -q 'metal-base' "$W_ERR" \
	&& ok "E1: an editor whose generator was not rendered ends with 4 and the name is said" \
	|| bad "E1: an editor whose generator was not rendered ends with 4 and the name is said (rc=${W_RC}: $(cat "$W_ERR"))"
# =============================================================================
# C1 / C2 / C4: the `heredoc` render cuts the cron text out; it never runs a line that writes to the real place
# =============================================================================
HERE_REPO="$T/hererepo"; mkdir -p "$HERE_REPO/scripts"
HERE_REAL_NAME='metal-c1-never-written'   # a name that must never show up under a real /etc/cron.d
cat > "$HERE_REPO/scripts/install-marker-cron.sh" <<'EOF'
#!/usr/bin/env bash
cat > /etc/cron.d/metal-c1-never-written <<CRON
*/5 * * * * root true
CRON
EOF
write_registry "$T/c1.tsv" "scripts/install-marker-cron.sh|generator|${HERE_REAL_NAME}|cron-d|heredoc|-|full|-"
run_with_registry c1 "$HERE_REPO" "$T/c1.tsv"
[ "$W_RC" -eq 4 ] && grep -q "no heredoc for ${HERE_REAL_NAME}" "$W_ERR" && [ ! -e "/etc/cron.d/${HERE_REAL_NAME}" ] \
	&& ok "C1: a 'cat > /etc/cron.d/<name> <<CRON' marker line ends with 4 and nothing is written to /etc/cron.d" \
	|| bad "C1: a 'cat > /etc/cron.d/<name> <<CRON' marker line ends with 4 and nothing is written to /etc/cron.d (rc=${W_RC}: $(cat "$W_ERR"))"
grep -qE '/etc/cron|crontab' "$T/w-c1/.work/${HERE_REAL_NAME}/heredoc-render.sh" 2>/dev/null \
	&& bad "C1: no render script holds the marker line" \
	|| ok "C1: no render script holds the marker line"

# the read form, with a variable that is not EXPECTED, after a marker line: only the read form is taken, the marker is not
cat > "$HERE_REPO/scripts/install-read-cron.sh" <<'EOF'
#!/usr/bin/env bash
cat > /etc/cron.d/metal-c1-never-written <<CRON
should never be run
CRON
read -r -d '' MY_TEXT <<CRON || true
*/10 * * * * ${CRON_USER} bash ${REPO_PATH}/job.sh
CRON
EOF
write_registry "$T/c1b.tsv" "scripts/install-read-cron.sh|generator|metal-read|cron-d|heredoc|REPO_PATH=/srv/x;CRON_USER=u1|full|-"
run_with_registry c1b "$HERE_REPO" "$T/c1b.tsv"
[ "$W_RC" -eq 0 ] && [ "$(cat "$T/w-c1b/metal-read.cron")" = '*/10 * * * * u1 bash /srv/x/job.sh' ] \
	&& ok "C1: the read form with its own variable name renders the text of that variable (and not the marker line before it)" \
	|| bad "C1: the read form with its own variable name renders the text of that variable (rc=${W_RC}: $(cat "$W_ERR"))"
grep -qE '/etc/cron|crontab' "$T/w-c1b/.work/metal-read/heredoc-render.sh" \
	&& bad "C1: the read form's render script holds no marker line" \
	|| ok "C1: the read form's render script holds no marker line"

# C2: every render script of the real registry is free of a line that writes to the real cron places
HEREDOC_ROWS="$(tail -n +2 "$CRON_REGISTRY_PATH" | awk -F'\t' '$5=="heredoc"{n++} END{print n+0}')"
HEREDOC_SCRIPTS="$(find "$REAL_OUT/$CRON_RENDER_WORK_NAME" -name heredoc-render.sh | wc -l | tr -d ' ')"
[ "$HEREDOC_ROWS" -gt 0 ] && [ "$HEREDOC_ROWS" = "$HEREDOC_SCRIPTS" ] \
	&& ok "C2: one render script per heredoc row of the real registry (${HEREDOC_SCRIPTS}; so the grep below means something)" \
	|| bad "C2: one render script per heredoc row of the real registry (rows ${HEREDOC_ROWS}, scripts ${HEREDOC_SCRIPTS})"
C2_HITS="$(find "$REAL_OUT/$CRON_RENDER_WORK_NAME" -name heredoc-render.sh -exec grep -lE '/etc/cron|crontab' {} + | wc -l | tr -d ' ')"
[ "$C2_HITS" = 0 ] \
	&& ok "C2: no render script of the real registry has a line that touches /etc/cron* or a crontab" \
	|| bad "C2: no render script of the real registry has a line that touches /etc/cron* or a crontab (${C2_HITS} do)"

# C4: render_values `-` is "no value": the row renders, and no assignment of a variable named - is made
cat > "$HERE_REPO/scripts/install-novalue-cron.sh" <<'INSTALLER'
#!/usr/bin/env bash
cat > /etc/cron.d/metal-novalue <<EOF
*/5 * * * * root true
EOF
INSTALLER
write_registry "$T/c4.tsv" "scripts/install-novalue-cron.sh|generator|metal-novalue|cron-d|heredoc|-|full|-"
run_with_registry c4 "$HERE_REPO" "$T/c4.tsv"
[ "$W_RC" -eq 0 ] && [ "$(cat "$T/w-c4/metal-novalue.cron")" = '*/5 * * * * root true' ] \
	&& ok "C4: a heredoc row whose render_values is - renders" \
	|| bad "C4: a heredoc row whose render_values is - renders (rc=${W_RC}: $(cat "$W_ERR"))"
grep -qE '^-=' "$T/w-c4/.work/metal-novalue/heredoc-render.sh" \
	&& bad "C4: no '-=' assignment is made for the - value" \
	|| ok "C4: no '-=' assignment is made for the - value"

# =============================================================================
# R2, last: the checkout's working tree is what it was before any render of this run
# =============================================================================
[ "$TREE_AT_START" = "$(tree_state)" ] \
	&& ok "R2: the checkout's working tree is unchanged after every render of this run (git status, ignored files included)" \
	|| bad "R2: the checkout's working tree is unchanged after every render of this run"

t_summary cron-render
