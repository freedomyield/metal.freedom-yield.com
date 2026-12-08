#!/usr/bin/env bash
# test-cron-generators-lint.sh — proves every repo cron-content generator
# produces output that passes scripts/check-cron-file.sh in full (H2 task,
# 2026-08-06).
#
# Why this exists: the design spec (docs/superpowers/specs/
# 2026-08-06-single-source-of-truth-design.md §8) relies on check-cron-file.sh
# being a binary, always-green gate ("9 本の installer が必ず通る経路"). A
# same-day production audit found the opposite — 11 of 16 deployed files
# violated Rule 3, and the repo's OWN generators (scripts/vps-bootstrap.sh
# in particular) would have reproduced the defect on a fresh install,
# because check-cron-file.sh had never actually been run against their
# output. This suite closes that gap once, for every generator, instead of
# leaving it to each installer's own (partial, inconsistent) test coverage.
#
# CHAIN: none — every generator is rendered by cron_render_all (tests/lib/cron-render.sh; the registry
#        tests/lib/cron-generators.tsv says how: an installer run with its own FYD_* overrides, its
#        heredoc cut out and printed in an isolated subshell, or an installer run against fake
#        ssh / crontab binaries; an editor row is laid over its generator's file). This suite only
#        lints what was rendered. /etc/cron.d is never touched, and no file inside this checkout is
#        ever mutated (every render writes under one temp dir; the installers' repo paths point at
#        a synthetic fake repo there, or — read-only existence checks only — at this checkout).
#
# Usage:
#   bash tests/cron-generators-lint/test-cron-generators-lint.sh

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
CHECKER="${REPO_ROOT}/scripts/check-cron-file.sh"
BOOTSTRAP="${REPO_ROOT}/scripts/vps-bootstrap.sh"

if [ ! -x "$CHECKER" ]; then
	echo "FATAL: checker not found/executable at $CHECKER" >&2
	exit 1
fi

# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

WORK="$(tg_make_tmpdir cron-gen-lint-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
teardown() { tg_remove_tmpdir "$WORK"; }
trap teardown EXIT

lint_file_is_clean() {
	# $1 = label, $2 = path to a candidate cron file
	local label="$1" f="$2" out rc
	out="$(bash "$CHECKER" "$f" 2>&1)"
	rc=$?
	if [ "$rc" -eq 0 ]; then
		ok "lint: ${label} passes check-cron-file.sh (exit 0)"
	else
		bad "lint: ${label} passes check-cron-file.sh (exit 0) — actual rc=$rc, out:
$out"
	fi
}

# failure_notice_is_wired <label> <cron file name> <path to a candidate cron file> [<handled codes the generator must pass, e.g. 1,2>]
# (docs/CRON_CONVENTIONS.md 7) every cron line of this generator that carries the end marker `=== <name> end ... rc=$rc ===` must call
# `notify-cron-rc.sh <cron file name> "$rc"` after it (followed by exactly the handled codes given as the 4th argument, or by nothing when none is given:
# the 3rd argument of notify-cron-rc.sh is a per-job fact, so a changed list is a red test), so a failing job reaches fyd_notify once. At least one marker line must exist (a file
# with no marker line would pass for the wrong reason), and the marker's name must be the cron file name (the job name is the file name).
failure_notice_is_wired() {
	local label="$1" job="$2" f="$3" handled_codes="${4:-}" marker_lines wired_lines marker_re wired_re
	marker_re="=== ${job} end .*rc=[$]rc ==="
	wired_re="${marker_re}\"; bash [^ ]*/scripts/notify-cron-rc[.]sh ${job} \"[$]rc\"${handled_codes:+ ${handled_codes}}; [}]"
	marker_lines="$(grep -cE "$marker_re" "$f" || true)"
	wired_lines="$(grep -cE "$wired_re" "$f" || true)"
	if [ "${marker_lines:-0}" -ge 1 ] && [ "$marker_lines" = "$wired_lines" ]; then
		ok "failure notice: ${label} calls notify-cron-rc.sh ${job} \"\$rc\" after its end marker (${wired_lines} line(s))"
	else
		bad "failure notice: ${label} calls notify-cron-rc.sh ${job} \"\$rc\" after its end marker (marker lines=${marker_lines:-0}, wired=${wired_lines:-0})"
	fi
}


# =============================================================================
# Rendering: every generator is rendered ONCE by cron_render_all (tests/lib/cron-render.sh; the registry
# tests/lib/cron-generators.tsv names how each one is rendered — `override`, `heredoc` or `fake-remote`).
# This suite only reads the result and lints the rows the registry marks lint=full. It never renders by itself.
# Nothing is written to /etc/cron.d, a real crontab or this checkout: every render writes under $RENDERED.
# =============================================================================

# shellcheck source=tests/lib/cron-render.sh
. "$REPO_ROOT/tests/lib/cron-render.sh"
RENDERED="$WORK/rendered"
cron_render_all "$RENDERED" 2>"$WORK/cron-render.err"
RC=$?
[ "$RC" -eq 0 ] || bad "cron_render_all renders every registered generator (rc=$RC, stderr: $(cat "$WORK/cron-render.err"))"

# lint_row_facts <cron name> (ROW_KIND = the registry kind of the row: a generator and the editor laid over it share a cron name) — the facts of one lint=full row that the registry does not carry (one table, here):
#   ROW_LABEL      the name this suite prints for the row
#   ROW_NOTICE     "yes" when the row's end-marker lines must call notify-cron-rc.sh; ROW_CODES = the handled codes it must pass
#   ROW_PRELUDE    how the row's render is reported: bootstrap (a vps-bootstrap.sh heredoc) / heredoc (another heredoc) / generate (an installer run)
lint_row_facts() {
	ROW_NOTICE=yes; ROW_CODES=''; ROW_PRELUDE=generate
	case "${ROW_KIND}:$1" in
		generator:metal-server-status|generator:metal-node-info|generator:metal-daily-status|generator:metal-anomalies)
			ROW_LABEL="vps-bootstrap.sh:$1"; ROW_PRELUDE=bootstrap ;;
		generator:metal-watch-validators)         ROW_LABEL=install-watch-cron.sh ;;
		generator:metal-anchor-watch)             ROW_LABEL=install-anchor-watch-alert-only.sh ;;
		generator:metal-host-drift)               ROW_LABEL=install-metal-host-drift-cron.sh; ROW_CODES=1 ;;
		generator:metal-host-advance)             ROW_LABEL=install-metal-host-advance-cron.sh ;;
		generator:metal-identity-pins)            ROW_LABEL=install-metal-identity-pins-cron.sh; ROW_CODES=2,4 ;;
		generator:metal-pulsevm-watch)            ROW_LABEL=install-metal-pulsevm-watch-cron.sh; ROW_CODES=3 ;;
		generator:metal-reward-tracker)           ROW_LABEL=install-reward-tracker-cron.sh ;;
		generator:metal-anchor-publish-health)    ROW_LABEL=install-metal-anchor-publish-health-cron.sh; ROW_CODES=2,4,5; ROW_PRELUDE=heredoc ;;
		editor:metal-anomalies)         ROW_LABEL="install-anomalies-web-origin-env.sh (on vps-bootstrap.sh:metal-anomalies)"; ROW_NOTICE=no ;;
		*) return 1 ;;
	esac
}

# lint_row_prelude <cron name> <file> — the "the render worked" lines that come before the lint of a row.
lint_row_prelude() {
	local name="$1" f="$2" err
	err="$(cron_render_work_dir "$RENDERED" "$name")/render.err"
	case "$ROW_PRELUDE" in
		bootstrap)
			[ -s "$f" ] \
				&& ok "extract: found the ${name} heredoc in scripts/vps-bootstrap.sh" \
				|| bad "extract: found the ${name} heredoc in scripts/vps-bootstrap.sh"
			[ -s "$f" ] && [ ! -s "$err" ] \
				&& ok "render: ${name} heredoc renders cleanly (no stderr, rc=0)" \
				|| bad "render: ${name} heredoc renders cleanly (stderr: $(cat "$err" 2>/dev/null))" ;;
		heredoc)
			[ -s "$f" ] \
				&& ok "extract: found the EXPECTED heredoc in ${ROW_LABEL}" \
				|| bad "extract: found the EXPECTED heredoc in ${ROW_LABEL}"
			[ -s "$f" ] && [ ! -s "$err" ] \
				&& ok "render: ${ROW_LABEL} heredoc renders cleanly" \
				|| bad "render: ${ROW_LABEL} heredoc renders cleanly (stderr: $(cat "$err" 2>/dev/null))" ;;
		generate)
			if [ "$ROW_KIND" = editor ]; then
				[ -f "$f" ] && grep -qxF 'WEB_ORIGIN_IP=192.0.2.10' "$f" \
					&& ok "generate: install-anomalies-web-origin-env.sh adds WEB_ORIGIN_IP to bootstrap's metal-anomalies" \
					|| bad "generate: install-anomalies-web-origin-env.sh adds WEB_ORIGIN_IP to bootstrap's metal-anomalies"
			else
				[ -f "$f" ] \
					&& ok "generate: ${ROW_LABEL} writes a candidate file" \
					|| bad "generate: ${ROW_LABEL} writes a candidate file"
			fi ;;
	esac
}

# lint_row_extras <cron name> <file> — the checks that belong to one installer only (kept as they were before the move).
lint_row_extras() {
	local name="$1" f="$2" again
	case "$name" in
		metal-pulsevm-watch|metal-reward-tracker)
			# Rule 6 is satisfied here DYNAMICALLY, not by an allowlist entry: the checker script sources scripts/lib/side-effects.sh,
			# so check-cron-file.sh resolves it as side-effecting on its own. Assert both halves — the file carries FY_LIVE=1, and the
			# linter names the script as the reason — so a refactor that stops sourcing the lib cannot quietly turn Rule 6 into a no-op.
			local script="check-pulsevm-upstream.sh"
			[ "$name" = metal-reward-tracker ] && script="reward-tracker.sh"
			grep -qE '^FY_LIVE=1$' "$f" \
				&& ok "${ROW_LABEL}: env header carries FY_LIVE=1" \
				|| bad "${ROW_LABEL}: env header missing FY_LIVE=1"
			bash "$CHECKER" "$f" 2>&1 | grep -q "FY_LIVE=1 present (required by:.*${script}" \
				&& ok "${ROW_LABEL}: Rule 6 detects the checker dynamically (no allowlist entry needed)" \
				|| bad "${ROW_LABEL}: Rule 6 did not name ${script} as the reason" ;;
	esac
	case "${ROW_KIND}:${name}" in
		generator:metal-reward-tracker)
			# Idempotency: re-running against the SAME target with no change must report clean rather than re-writing.
			again="$(cron_render_rerun "$RENDERED" "$name" 2>&1)"
			printf '%s' "$again" | grep -q 'already up to date' \
				&& ok "install-reward-tracker-cron.sh: re-running with no change is idempotent (no-op)" \
				|| bad "install-reward-tracker-cron.sh: re-run did not report idempotent no-op" "$again" ;;
		editor:metal-anomalies)
			again="$(cron_render_rerun "$RENDERED" "$name" 2>&1)"
			printf '%s' "$again" | grep -q 'no change' \
				&& ok "install-anomalies-web-origin-env.sh: re-running with the same value is idempotent (no-op)" \
				|| bad "install-anomalies-web-origin-env.sh: re-run did not report idempotent no-op" ;;
	esac
}

# ---- the lint of every lint=full row of the registry (the rows marked lint=none are not linted: their reason is in the registry)
while IFS=$'\t' read -r reg_path reg_kind reg_name reg_cron_kind reg_render reg_values reg_lint reg_reason; do
	[ "$reg_lint" = full ] || continue
	ROW_KIND="$reg_kind"
	if ! lint_row_facts "$reg_name"; then
		bad "lint table: no facts for the lint=full row ${reg_name} (add it to lint_row_facts)"
		continue
	fi
	ROW_FILE="$RENDERED/${reg_name}.cron"
	lint_row_prelude "$reg_name" "$ROW_FILE"
	lint_file_is_clean "$ROW_LABEL" "$ROW_FILE"
	if [ "$ROW_NOTICE" = yes ]; then failure_notice_is_wired "$ROW_LABEL" "$reg_name" "$ROW_FILE" "$ROW_CODES"; fi
	lint_row_extras "$reg_name" "$ROW_FILE"
done < <(tail -n +2 "$CRON_REGISTRY_PATH")

# ---- mutation check: the pre-fix shape (real production defect, quoted
# verbatim in the H2 brief) must FAIL lint — proves the detector actually
# catches the defect this generator fix closes, i.e. "revert one generator
# -> lint goes red".
cat > "$WORK/mutation-pre-fix-node-info" <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/bin:/usr/bin:/bin
*/5 * * * * cronuser cd /home/cronuser/metal.freedom-yield.com && bash scripts/node-info.sh && bash scripts/push-to-web-host.sh validator.json >> /var/log/node-info.log 2>&1
EOF
bash "$CHECKER" "$WORK/mutation-pre-fix-node-info" >"$WORK/mutation.out" 2>&1
RC=$?
[ "$RC" -eq 1 ] \
	&& ok "mutation: pre-fix metal-node-info shape (no markers, un-braced chain) fails lint" \
	|| bad "mutation: pre-fix metal-node-info shape fails lint (actual rc=$RC)"
grep -q 'found a chain that redirects only the last command' "$WORK/mutation.out" \
	&& ok "mutation: failure is specifically Rule 2 (un-braced chain), matching the cited defect" \
	|| bad "mutation: failure is specifically Rule 2 (out: $(cat "$WORK/mutation.out"))"

# ---- summary ------------------------------------------------------------------
t_summary cron-generators-lint
