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
# CHAIN: none — every generator below is invoked in test-harness mode
#        (tempdir targets / synthetic fake repos via each installer's own
#        FYD_* override, or — for the two installers with no override at
#        all — by extracting and rendering their heredoc in an isolated
#        subshell, the exact technique tests/anchor-publish-health/
#        test-install-metal-anchor-publish-health-cron.sh already uses).
#        /etc/cron.d is never touched, and no file inside this checkout is
#        ever mutated (every FYD_REPO_DIR / FYD_REPO_PATH below points at
#        either a synthetic tmp fake-repo, or — read-only existence checks
#        only, never a write target — this checkout's own REPO_ROOT).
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
# Group A: scripts/vps-bootstrap.sh's 4 embedded generators. No FYD_*
# override exists (curl-piped bootstrap script, always writes real
# /etc/cron.d/ + touches real /var/log/ as root) — so each heredoc BODY is
# extracted verbatim (between its `cat > /etc/cron.d/<name> <<EOF` line and
# the matching bare `EOF`) and rendered in an isolated subshell with
# DEPLOY_USER/DEPLOY_DIR set, exactly as the real function would interpolate
# them, minus the root-only write/chown/systemctl side effects.
# =============================================================================

extract_heredoc_body() {
	# $1 = cron basename (e.g. metal-server-status) -> prints the heredoc body
	local name="$1"
	awk -v pat="cat > /etc/cron.d/${name} <<EOF" \
		'index($0, pat){flag=1; next} flag && /^EOF$/{exit} flag{print}' \
		"$BOOTSTRAP"
}

render_bootstrap_cron() {
	# $1 = cron basename -> prints the rendered cron file content on stdout
	local name="$1" body render
	body="$(extract_heredoc_body "$name")"
	render="$(mktemp -p "$WORK")"
	{
		printf '#!/usr/bin/env bash\nset -euo pipefail\n'
		printf 'DEPLOY_USER="cronuser"\nDEPLOY_DIR="/home/cronuser/metal.freedom-yield.com"\n'
		printf 'cat <<EOF\n'
		printf '%s\n' "$body"
		printf 'EOF\n'
	} > "$render"
	bash "$render"
}

for name in metal-server-status metal-node-info metal-daily-status metal-anomalies; do
	BODY="$(extract_heredoc_body "$name")"
	[ -n "$BODY" ] \
		&& ok "extract: found the ${name} heredoc in scripts/vps-bootstrap.sh" \
		|| bad "extract: found the ${name} heredoc in scripts/vps-bootstrap.sh"

	OUT="$WORK/${name}"
	render_bootstrap_cron "$name" > "$OUT" 2>"$WORK/${name}.err"
	RC=$?
	[ "$RC" -eq 0 ] && [ ! -s "$WORK/${name}.err" ] \
		&& ok "render: ${name} heredoc renders cleanly (no stderr, rc=0)" \
		|| bad "render: ${name} heredoc renders cleanly (rc=$RC, stderr: $(cat "$WORK/${name}.err" 2>/dev/null))"

	lint_file_is_clean "vps-bootstrap.sh:${name}" "$OUT"
	failure_notice_is_wired "vps-bootstrap.sh:${name}" "$name" "$OUT"
done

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

# =============================================================================
# Group B: standalone scripts/install-*-cron.sh installers that already
# support a test-harness target override. Run for real against a tempdir /
# synthetic fake repo (never this checkout's real files), then lint the
# result.
# =============================================================================

# ---- install-watch-cron.sh --------------------------------------------------
WATCH_OUT="$WORK/watch-cron-file"
FYD_CRON_USER=cronuser FYD_CRON_FILE="$WATCH_OUT" FYD_BACKUP_DIR="$WORK/watch-backups" FYD_REPO_DIR="$WORK/watch-fake-repo" \
	bash "${REPO_ROOT}/scripts/install-watch-cron.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$WATCH_OUT" ] \
	&& ok "generate: install-watch-cron.sh writes a candidate file" \
	|| bad "generate: install-watch-cron.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-watch-cron.sh" "$WATCH_OUT"
failure_notice_is_wired "install-watch-cron.sh" metal-watch-validators "$WATCH_OUT"

# ---- install-anchor-watch-alert-only.sh -------------------------------------
AW_FAKE_REPO="$WORK/anchor-watch-fake-repo"
mkdir -p "$AW_FAKE_REPO/scripts/lib"
printf '#!/usr/bin/env bash\ntrue\n' > "$AW_FAKE_REPO/scripts/notify-anchor-transition.sh"
printf '#!/usr/bin/env bash\ntrue\n' > "$AW_FAKE_REPO/scripts/lib/notify-send.sh"
printf '#!/usr/bin/env bash\ntrue\n' > "$AW_FAKE_REPO/scripts/watch-anchor-events.sh"
AW_OUT="$WORK/anchor-watch-cron-file"
REPO="$AW_FAKE_REPO" FYD_ANCHOR_WATCH_CRON="$AW_OUT" \
	bash "${REPO_ROOT}/scripts/install-anchor-watch-alert-only.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$AW_OUT" ] \
	&& ok "generate: install-anchor-watch-alert-only.sh writes a candidate file" \
	|| bad "generate: install-anchor-watch-alert-only.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-anchor-watch-alert-only.sh" "$AW_OUT"
failure_notice_is_wired "install-anchor-watch-alert-only.sh" metal-anchor-watch "$AW_OUT"

# ---- install-metal-host-drift-cron.sh (REPO_PATH is read-only-checked
# against this checkout's real scripts/check-host-drift.sh; nothing is
# written there) --------------------------------------------------------------
HD_OUT="$WORK/host-drift-cron-file"
FYD_CRON_TARGET="$HD_OUT" FYD_REPO_PATH="$REPO_ROOT" FYD_BACKUP_DIR="$WORK/hd-backups" \
	bash "${REPO_ROOT}/scripts/install-metal-host-drift-cron.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$HD_OUT" ] \
	&& ok "generate: install-metal-host-drift-cron.sh writes a candidate file" \
	|| bad "generate: install-metal-host-drift-cron.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-metal-host-drift-cron.sh" "$HD_OUT"
failure_notice_is_wired "install-metal-host-drift-cron.sh" metal-host-drift "$HD_OUT" 1

# ---- install-metal-host-advance-cron.sh --------------------------------------
HA_OUT="$WORK/host-advance-cron-file"
FYD_CRON_TARGET="$HA_OUT" FYD_REPO_PATH="$REPO_ROOT" FYD_BACKUP_DIR="$WORK/ha-backups" \
	bash "${REPO_ROOT}/scripts/install-metal-host-advance-cron.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$HA_OUT" ] \
	&& ok "generate: install-metal-host-advance-cron.sh writes a candidate file" \
	|| bad "generate: install-metal-host-advance-cron.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-metal-host-advance-cron.sh" "$HA_OUT"
failure_notice_is_wired "install-metal-host-advance-cron.sh" metal-host-advance "$HA_OUT"

# ---- install-metal-identity-pins-cron.sh -------------------------------------
IP_OUT="$WORK/identity-pins-cron-file"
FYD_CRON_TARGET="$IP_OUT" FYD_REPO_PATH="$REPO_ROOT" FYD_BACKUP_DIR="$WORK/ip-backups" \
	bash "${REPO_ROOT}/scripts/install-metal-identity-pins-cron.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$IP_OUT" ] \
	&& ok "generate: install-metal-identity-pins-cron.sh writes a candidate file" \
	|| bad "generate: install-metal-identity-pins-cron.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-metal-identity-pins-cron.sh" "$IP_OUT"
failure_notice_is_wired "install-metal-identity-pins-cron.sh" metal-identity-pins "$IP_OUT" 2,4

# ---- install-metal-pulsevm-watch-cron.sh --------------------------------------
PV_OUT="$WORK/pulsevm-watch-cron-file"
FYD_CRON_TARGET="$PV_OUT" FYD_REPO_PATH="$REPO_ROOT" FYD_BACKUP_DIR="$WORK/pv-backups" \
	bash "${REPO_ROOT}/scripts/install-metal-pulsevm-watch-cron.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$PV_OUT" ] \
	&& ok "generate: install-metal-pulsevm-watch-cron.sh writes a candidate file" \
	|| bad "generate: install-metal-pulsevm-watch-cron.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-metal-pulsevm-watch-cron.sh" "$PV_OUT"
failure_notice_is_wired "install-metal-pulsevm-watch-cron.sh" metal-pulsevm-watch "$PV_OUT" 3
# Rule 6 is satisfied here DYNAMICALLY, not by an allowlist entry:
# check-pulsevm-upstream.sh sources scripts/lib/side-effects.sh, so
# check-cron-file.sh resolves it as side-effecting on its own. Assert both
# halves — that the generated file carries FY_LIVE=1, and that the linter
# names this script as the reason — so a future refactor that stops sourcing
# the lib cannot quietly turn Rule 6 into a no-op for this cron.
grep -qE '^FY_LIVE=1$' "$PV_OUT" \
	&& ok "install-metal-pulsevm-watch-cron.sh: env header carries FY_LIVE=1" \
	|| bad "install-metal-pulsevm-watch-cron.sh: env header missing FY_LIVE=1"
bash "$CHECKER" "$PV_OUT" 2>&1 | grep -q 'FY_LIVE=1 present (required by:.*check-pulsevm-upstream.sh' \
	&& ok "install-metal-pulsevm-watch-cron.sh: Rule 6 detects the checker dynamically (no allowlist entry needed)" \
	|| bad "install-metal-pulsevm-watch-cron.sh: Rule 6 did not name check-pulsevm-upstream.sh as the reason"

# ---- install-reward-tracker-cron.sh -----------------------------------------
RT_OUT="$WORK/reward-tracker-cron-file"
FYD_CRON_TARGET="$RT_OUT" FYD_REPO_PATH="$REPO_ROOT" FYD_BACKUP_DIR="$WORK/rt-backups" \
	bash "${REPO_ROOT}/scripts/install-reward-tracker-cron.sh" >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && [ -f "$RT_OUT" ] \
	&& ok "generate: install-reward-tracker-cron.sh writes a candidate file" \
	|| bad "generate: install-reward-tracker-cron.sh writes a candidate file (rc=$RC)"
lint_file_is_clean "install-reward-tracker-cron.sh" "$RT_OUT"
failure_notice_is_wired "install-reward-tracker-cron.sh" metal-reward-tracker "$RT_OUT"
# Same dynamic-Rule-6 shape as install-metal-pulsevm-watch-cron.sh above:
# reward-tracker.sh sources scripts/lib/side-effects.sh, so check-cron-file.sh
# resolves it as side-effecting without an allowlist entry.
grep -qE '^FY_LIVE=1$' "$RT_OUT" \
	&& ok "install-reward-tracker-cron.sh: env header carries FY_LIVE=1" \
	|| bad "install-reward-tracker-cron.sh: env header missing FY_LIVE=1"
bash "$CHECKER" "$RT_OUT" 2>&1 | grep -q 'FY_LIVE=1 present (required by:.*reward-tracker.sh' \
	&& ok "install-reward-tracker-cron.sh: Rule 6 detects the checker dynamically (no allowlist entry needed)" \
	|| bad "install-reward-tracker-cron.sh: Rule 6 did not name reward-tracker.sh as the reason"
# Idempotency (task brief requirement: "既存 install script と同じ冪等性") —
# re-running against the SAME target with no change must report clean rather
# than re-writing.
RT_REPEAT_OUT="$(FYD_CRON_TARGET="$RT_OUT" FYD_REPO_PATH="$REPO_ROOT" FYD_BACKUP_DIR="$WORK/rt-backups" \
	bash "${REPO_ROOT}/scripts/install-reward-tracker-cron.sh" 2>&1)"
printf '%s' "$RT_REPEAT_OUT" | grep -q 'already up to date' \
	&& ok "install-reward-tracker-cron.sh: re-running with no change is idempotent (no-op)" \
	|| bad "install-reward-tracker-cron.sh: re-run did not report idempotent no-op" "$RT_REPEAT_OUT"

# ---- install-anomalies-web-origin-env.sh -------------------------------------
# Not a whole-file generator: it edits the metal-anomalies file that
# vps-bootstrap.sh generates, adding the WEB_ORIGIN_IP env line (web-probe
# design spec 2026-09-24 §3.6). So lint the COMPOSITION — bootstrap's rendered
# metal-anomalies with the installer applied — which is exactly the file the
# validator host ends up carrying. 192.0.2.10 is an RFC 5737 doc address.
WO_OUT="$WORK/web-origin-env-cron-file"
render_bootstrap_cron metal-anomalies > "$WO_OUT"
FYD_CRON_TARGET="$WO_OUT" FYD_BACKUP_DIR="$WORK/wo-backups" \
	bash "${REPO_ROOT}/scripts/install-anomalies-web-origin-env.sh" --origin-ip=192.0.2.10 >/dev/null 2>&1
RC=$?
[ "$RC" -eq 0 ] && grep -qxF 'WEB_ORIGIN_IP=192.0.2.10' "$WO_OUT" \
	&& ok "generate: install-anomalies-web-origin-env.sh adds WEB_ORIGIN_IP to bootstrap's metal-anomalies" \
	|| bad "generate: install-anomalies-web-origin-env.sh adds WEB_ORIGIN_IP to bootstrap's metal-anomalies (rc=$RC)"
lint_file_is_clean "install-anomalies-web-origin-env.sh (on vps-bootstrap.sh:metal-anomalies)" "$WO_OUT"
WO_REPEAT_OUT="$(FYD_CRON_TARGET="$WO_OUT" FYD_BACKUP_DIR="$WORK/wo-backups" \
	bash "${REPO_ROOT}/scripts/install-anomalies-web-origin-env.sh" --origin-ip=192.0.2.10 2>&1)"
printf '%s' "$WO_REPEAT_OUT" | grep -q 'no change' \
	&& ok "install-anomalies-web-origin-env.sh: re-running with the same value is idempotent (no-op)" \
	|| bad "install-anomalies-web-origin-env.sh: re-run did not report idempotent no-op"


# =============================================================================
# Group C: install-metal-anchor-publish-health-cron.sh — no FYD_* override
# at all (always root, always /etc/cron.d/metal-anchor-publish-health), so
# extract + render its `read -r -d '' EXPECTED <<CRON ... CRON` heredoc the
# same way its own dedicated test does.
# =============================================================================

AH_INSTALLER="${REPO_ROOT}/scripts/install-metal-anchor-publish-health-cron.sh"
AH_HEREDOC="$WORK/ah-heredoc-block.sh"
awk '/<<CRON/{flag=1} flag{print} /^CRON$/{if (flag && NR>1) exit}' "$AH_INSTALLER" > "$AH_HEREDOC"
[ -s "$AH_HEREDOC" ] \
	&& ok "extract: found the EXPECTED heredoc in install-metal-anchor-publish-health-cron.sh" \
	|| bad "extract: found the EXPECTED heredoc in install-metal-anchor-publish-health-cron.sh"

AH_RENDER="$WORK/ah-render.sh"
{
	printf '#!/usr/bin/env bash\nset -euo pipefail\n'
	printf 'REPO_PATH="/home/cronuser/metal.freedom-yield.com"\nCRON_USER="cronuser"\n'
	cat "$AH_HEREDOC"
	printf 'printf "%%s\\n" "$EXPECTED"\n'
} > "$AH_RENDER"
AH_OUT="$WORK/anchor-publish-health-cron-file"
bash "$AH_RENDER" > "$AH_OUT" 2>"$WORK/ah-render.err"
RC=$?
[ "$RC" -eq 0 ] && [ ! -s "$WORK/ah-render.err" ] \
	&& ok "render: install-metal-anchor-publish-health-cron.sh heredoc renders cleanly" \
	|| bad "render: install-metal-anchor-publish-health-cron.sh heredoc renders cleanly (rc=$RC, stderr: $(cat "$WORK/ah-render.err" 2>/dev/null))"
lint_file_is_clean "install-metal-anchor-publish-health-cron.sh" "$AH_OUT"
failure_notice_is_wired "install-metal-anchor-publish-health-cron.sh" metal-anchor-publish-health "$AH_OUT" 2,4,5

# ---- summary ------------------------------------------------------------------
t_summary cron-generators-lint
