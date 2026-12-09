#!/usr/bin/env bash
# tests/cycle-gate/scenario-test-endtime.sh
#
# Real-time scenario test: verify that, at the specified endTime, the two
# gated cron scripts (check-anomalies.sh, daily-status.sh) auto-stop while the
# five cycle-artifact-write scripts (gen-cycle-history.sh, uptime-history.sh,
# gen-evidence.sh, gen-renewal-ics.sh, node-info.sh) are never gated.
#
# cycle-artifact-write is "green (never gated)" by design (scripts/cycle-gate.sh;
# tests/cycle-gate/run-tests.sh T22), so only the cycle-aware-notify scripts stop.
#
# This test matches the operator's mental model of "set endTime → wait → see
# crons stop". It exercises the full pipeline:
#
#   1. set up cycle-gate-state.json approved for current cycle signature
#   2. start a time-aware mock RPC that serves "validator present" before
#      endTime and "validator absent" at/after endTime
#   3. Phase A — run the 7 scripts NOW (= before endTime): no script prints a
#      deferred marker, and each ungated script prints the "never gated" line
#   4. wait until endTime + 30 sec cushion
#   5. Phase B — run the 7 scripts (= after endTime): each gated script prints
#      a deferred marker; each ungated script still prints the "never gated"
#      line and no deferred marker
#
# Usage:
#   bash scenario-test-endtime.sh <ENDTIME_UNIX>
#
# Output: log lines to stdout. Exits 0 on full PASS, non-zero on any FAIL.

set -u

ENDTIME_UNIX="${1:?ENDTIME_UNIX argument required (= unix epoch seconds)}"
NOW=$(date +%s)
WAIT_TO=$((ENDTIME_UNIX + 30))
REMAINING=$((WAIT_TO - NOW))

if [ "${REMAINING}" -le 0 ]; then
	echo "ERROR: ENDTIME_UNIX (${ENDTIME_UNIX}) is already in the past; this test needs future endTime" >&2
	exit 2
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
FIXTURE_DIR="${TEST_DIR}/fixtures"

# Markers that mean "this script was stopped by the cycle gate" (one definition).
DEFERRED_MARKER_RE='deferred by cycle-gate|cycle-related alerts suppressed|skip digest push|fail-closed|deferred \(validator absent\)'
# What scripts/cycle-gate.sh prints for cycle-artifact-write (fixed string; grep -F).
UNGATED_GREEN_MARKER='[cycle-gate] cycle-artifact-write → green (never gated)'

# gated = cycle-aware-notify: stops after endTime.
GATED_SCRIPTS=(
	check-anomalies.sh
	daily-status.sh
)
# ungated = cycle-artifact-write: never gated, runs before and after endTime.
UNGATED_SCRIPTS=(
	gen-cycle-history.sh
	uptime-history.sh
	gen-evidence.sh
	gen-renewal-ics.sh
	node-info.sh
)

# macOS flock shim PATH (= same pattern as run-tests.sh)
if ! command -v flock >/dev/null 2>&1; then
	export PATH="${TEST_DIR}/bin:${PATH}"
fi

# --- find a free port + start time-aware mock RPC ---
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("",0)); print(s.getsockname()[1]); s.close()')
python3 "${TEST_DIR}/mock-rpc-timed.py" "${PORT}" "${ENDTIME_UNIX}" >/dev/null 2>&1 &
MOCK_PID=$!

# Empty until made, so cleanup under `set -u` never reads an unset name and
# never calls tg_remove_tmpdir on a dir that was not made.
TMP_STATE_DIR=""
TMP_REPO_BASE=""
TMP_OUT_DIR=""

cleanup() {
	[ -n "${MOCK_PID:-}" ] && kill "${MOCK_PID}" 2>/dev/null
	local d
	for d in "${TMP_STATE_DIR}" "${TMP_REPO_BASE}" "${TMP_OUT_DIR}"; do
		[ -n "$d" ] && tg_remove_tmpdir "$d"
	done
	return 0
}
trap cleanup EXIT

# wait for mock to be ready
for _ in 1 2 3 4 5; do
	if curl -sS -o /dev/null -w "%{http_code}" -X POST -d '{}' \
		"http://127.0.0.1:${PORT}/ext/bc/P" 2>/dev/null | grep -qE '^(200|404|500)$'; then
		break
	fi
	sleep 0.2
done

# --- set up state file + tmp repo base ---
TMP_STATE_DIR="$(tg_make_tmpdir scen_state)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
TMP_REPO_BASE="$(tg_make_tmpdir scen_repo)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
TMP_OUT_DIR="$(tg_make_tmpdir scen_out)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
PHASE_A_OUT="${TMP_OUT_DIR}/phase_a.log"
PHASE_B_OUT="${TMP_OUT_DIR}/phase_b.log"
mkdir -p "${TMP_REPO_BASE}/public/api" "${TMP_REPO_BASE}/scripts" "${TMP_REPO_BASE}/state"

# approved cycle signature matches chain when validator is present
cat > "${TMP_STATE_DIR}/cycle-gate-state.json" <<EOF
{
  "schemaVersion": 1,
  "approved_cycle_signature": "NodeID-TEST123-1700000000",
  "approved_dag_root_hash": "1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef",
  "approved_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF

# symlink cycle-gate + the 7 cycle scripts into tmp scripts dir so REPO_BASE
# isolation works correctly.
for s in cycle-gate.sh "${UNGATED_SCRIPTS[@]}" "${GATED_SCRIPTS[@]}"; do
	ln -s "${REPO_ROOT}/scripts/${s}" "${TMP_REPO_BASE}/scripts/${s}"
done
# check-anomalies.sh / daily-status.sh source scripts/lib/side-effects.sh
# relative to the repo root they are invoked from (C3 rollout, 2026-08-06) and
# refuse to run without it, so the isolated REPO_BASE needs it too. FY_LIVE is
# deliberately NOT set anywhere in this scenario: it asserts the cycle-gate
# DEFERRAL markers, and the scripts must reach their gate consultation without
# performing a single production side effect on the way.
mkdir -p "${TMP_REPO_BASE}/scripts/lib"
# All of scripts/lib/, not a hand-picked file: check-anomalies.sh also
# sources scripts/lib/web-probe.sh (2026-09-24).
for lib in "${REPO_ROOT}"/scripts/lib/*.sh; do
	ln -s "$lib" "${TMP_REPO_BASE}/scripts/lib/$(basename "$lib")"
done

# Minimal fixture data so scripts that read these don't crash before
# reaching their cycle-gate consultation.
cat > "${TMP_REPO_BASE}/public/api/validator.json" <<'VALJSON'
{
  "nodeId": "NodeID-TEST123",
  "startTime": 1700000000,
  "endTime": 9999999999,
  "uptime": { "network": 99.5 },
  "stake": { "self": "5900", "totalReceived": "0" },
  "bootstrap": { "pChain": true, "xChain": true, "cChain": true },
  "delegationFee": { "percent": "3.0" },
  "observedAt": "2026-06-29T00:00:00Z"
}
VALJSON
cat > "${TMP_REPO_BASE}/public/api/server-status.json" <<'STATJSON'
{
  "host": { "cpu": { "usedPercent": 10 }, "memory": { "usedPercent": 20 }, "disk": { "usedPercent": 30 } },
  "metalgo": { "peerCount": 100, "containerStatus": "running" }
}
STATJSON
echo '{"cycles":[]}' > "${TMP_REPO_BASE}/public/api/uptime-cycles.json"
echo '{"incidents":[]}' > "${TMP_REPO_BASE}/public/api/incidents.json"

ENV_BASE=(
	FY_STATE_DIR="${TMP_STATE_DIR}"
	METALGO_RPC="http://127.0.0.1:${PORT}"
	METALGO_API="http://127.0.0.1:${PORT}"
	PUBLIC_BASE="http://127.0.0.1:${PORT}"
	NODE_ID="NodeID-TEST123"
	FY_RPC_TIMEOUT=3
	REPO_BASE="${TMP_REPO_BASE}"
	REPO_ROOT="${TMP_REPO_BASE}"
	UPTIME_STATE_DIR="${TMP_REPO_BASE}/state"
	ANOMALY_STATE_DIR="${TMP_REPO_BASE}/state"
)

# --- run one script and return its stderr; treat any exit code as informational ---
# Args after script name are passed to the script itself.
run_one() {
	local script="$1"
	shift
	env "${ENV_BASE[@]}" \
		bash "${TMP_REPO_BASE}/scripts/${script}" "$@" 2>&1 || true
}

# --- run all 7 scripts (all take no args); print one "--- <label>: <script> ---" section each ---
# Provide minimal env shims so each script reaches its gate check before
# erroring on missing operational config (= the gate marker is what we
# assert on; per-script downstream errors after the gate are out of scope).
run_all() {
	local label="$1"
	local s
	for s in "${GATED_SCRIPTS[@]}" "${UNGATED_SCRIPTS[@]}"; do
		echo "--- $label: $s ---"
		run_one "$s" | sed 's/^/    /'
	done
}

# --- the part of <file> between "--- <phase>: <script> ---" and the next "--- " line ---
# Section lines are indented by run_all, so script output can never forge a header.
extract_script_section() {
	local phase="$1" script="$2" file="$3"
	awk -v target="--- ${phase}: ${script} ---" '
		$0 == target { in_section = 1; next }
		in_section && /^--- / { exit }
		in_section { print }
	' "${file}"
}

# Judgement parts. Fail closed: a missing or blank section is a FAIL (rc 1);
# only an explicit match of the expectation is a PASS (rc 0).
# gated: Phase A must hold no deferred marker; Phase B must hold one.
check_gated_section() {
	local phase="$1" script="$2" file="$3" section
	section="$(extract_script_section "${phase}" "${script}" "${file}")"
	printf '%s\n' "${section}" | grep -q '[^[:space:]]' || return 1
	if printf '%s\n' "${section}" | grep -qE "${DEFERRED_MARKER_RE}"; then
		[ "${phase}" = "PhaseB" ]
	else
		[ "${phase}" = "PhaseA" ]
	fi
}

# ungated: both phases must hold the "never gated" line and no deferred marker.
check_ungated_section() {
	local phase="$1" script="$2" file="$3" section
	section="$(extract_script_section "${phase}" "${script}" "${file}")"
	printf '%s\n' "${section}" | grep -q '[^[:space:]]' || return 1
	printf '%s\n' "${section}" | grep -qF "${UNGATED_GREEN_MARKER}" || return 1
	! printf '%s\n' "${section}" | grep -qE "${DEFERRED_MARKER_RE}"
}

# Judge every script of one phase; print one line each. Sets PHASE_PASS_COUNT,
# PHASE_GATED_PASS_COUNT, PHASE_UNGATED_PASS_COUNT, PHASE_TOTAL and
# PHASE_FAIL_LIST (globals) for the caller's summary.
evaluate_phase() {
	local phase="$1" file="$2" script
	PHASE_PASS_COUNT=0
	PHASE_GATED_PASS_COUNT=0
	PHASE_UNGATED_PASS_COUNT=0
	PHASE_TOTAL=$(( ${#GATED_SCRIPTS[@]} + ${#UNGATED_SCRIPTS[@]} ))
	PHASE_FAIL_LIST=()
	for script in "${GATED_SCRIPTS[@]}"; do
		if check_gated_section "${phase}" "${script}" "${file}"; then
			echo "  ✓ ${script} (gated): expected marker state for ${phase}"
			PHASE_PASS_COUNT=$((PHASE_PASS_COUNT + 1))
			PHASE_GATED_PASS_COUNT=$((PHASE_GATED_PASS_COUNT + 1))
		else
			echo "  ✗ ${script} (gated): unexpected marker state for ${phase}"
			PHASE_FAIL_LIST+=("${script}")
		fi
	done
	for script in "${UNGATED_SCRIPTS[@]}"; do
		if check_ungated_section "${phase}" "${script}" "${file}"; then
			echo "  ✓ ${script} (ungated): never-gated line present, no deferred marker"
			PHASE_PASS_COUNT=$((PHASE_PASS_COUNT + 1))
			PHASE_UNGATED_PASS_COUNT=$((PHASE_UNGATED_PASS_COUNT + 1))
		else
			echo "  ✗ ${script} (ungated): never-gated line missing or deferred marker present"
			PHASE_FAIL_LIST+=("${script}")
		fi
	done
}

# One line of per-group pass counts, measured by the last evaluate_phase.
echo_group_counts() {
	echo "  gated ${PHASE_GATED_PASS_COUNT}/${#GATED_SCRIPTS[@]}, ungated ${PHASE_UNGATED_PASS_COUNT}/${#UNGATED_SCRIPTS[@]}"
}

# --- Phase A: before endTime ---
NOW=$(date +%s)
ENDTIME_JST=$(TZ=Asia/Tokyo date -r "${ENDTIME_UNIX}" '+%Y-%m-%d %H:%M:%S JST')
NOW_JST=$(TZ=Asia/Tokyo date '+%Y-%m-%d %H:%M:%S JST')
echo "================================================================"
echo "scenario test: endTime = ${ENDTIME_JST} (= unix ${ENDTIME_UNIX})"
echo "starting Phase A at ${NOW_JST}"
echo "  expecting: ${#GATED_SCRIPTS[@]} gated + ${#UNGATED_SCRIPTS[@]} ungated scripts proceed normally"
echo "             (no deferred marker; ungated ones print the never-gated line)"
echo "================================================================"

run_all "PhaseA" > "${PHASE_A_OUT}" 2>&1

# Count deferred markers in the whole of Phase A — expect ZERO
PHASE_A_DEFERRED=$(grep -cE "${DEFERRED_MARKER_RE}" "${PHASE_A_OUT}" || true)
echo ""
echo "Phase A summary:"
echo "  total deferred markers: ${PHASE_A_DEFERRED}"
evaluate_phase "PhaseA" "${PHASE_A_OUT}"
echo "  Phase A: ${PHASE_PASS_COUNT}/${PHASE_TOTAL} scripts as expected"
echo_group_counts
if [ "${PHASE_A_DEFERRED}" -eq 0 ] && [ "${PHASE_PASS_COUNT}" -eq "${PHASE_TOTAL}" ]; then
	echo "  ✓ PASS Phase A — all ${PHASE_TOTAL} scripts proceeded (no deferred markers)"
	PHASE_A_PASS=1
else
	echo "  ✗ FAIL Phase A — missing: ${PHASE_FAIL_LIST[*]:-<none>}"
	grep -E "${DEFERRED_MARKER_RE}" "${PHASE_A_OUT}" | head -10
	PHASE_A_PASS=0
fi

# --- WAIT until endTime + 30 sec cushion ---
NOW=$(date +%s)
WAIT_SECS=$((WAIT_TO - NOW))
if [ "${WAIT_SECS}" -gt 0 ]; then
	echo ""
	echo "================================================================"
	echo "waiting ${WAIT_SECS} seconds until $(TZ=Asia/Tokyo date -r ${WAIT_TO} '+%H:%M:%S JST') before Phase B ..."
	echo "================================================================"
	# Progress dots every 30 sec
	while [ "$(date +%s)" -lt "${WAIT_TO}" ]; do
		REMAINING=$((WAIT_TO - $(date +%s)))
		[ "${REMAINING}" -le 0 ] && break
		printf '  [%s JST] %d sec remaining (= %d min %d sec)\n' \
			"$(TZ=Asia/Tokyo date '+%H:%M:%S')" \
			"${REMAINING}" "$((REMAINING / 60))" "$((REMAINING % 60))"
		sleep 30
	done
fi

# --- Phase B: at/after endTime ---
NOW_JST=$(TZ=Asia/Tokyo date '+%Y-%m-%d %H:%M:%S JST')
echo ""
echo "================================================================"
echo "starting Phase B at ${NOW_JST}"
echo "  expecting: ${#GATED_SCRIPTS[@]} gated scripts skip (gate deferred, validator absent);"
echo "             ${#UNGATED_SCRIPTS[@]} ungated scripts still run (never gated)"
echo "================================================================"

run_all "PhaseB" > "${PHASE_B_OUT}" 2>&1

echo ""
echo "Phase B summary (= expected marker state per script):"
evaluate_phase "PhaseB" "${PHASE_B_OUT}"
echo ""
echo "Phase B: ${PHASE_PASS_COUNT}/${PHASE_TOTAL} scripts as expected"
echo_group_counts
if [ "${PHASE_PASS_COUNT}" -eq "${PHASE_TOTAL}" ]; then
	echo "  ✓ PASS Phase B — gated scripts auto-stopped after endTime, ungated scripts never gated"
	PHASE_B_PASS=1
else
	echo "  ✗ FAIL Phase B — missing: ${PHASE_FAIL_LIST[*]:-<none>}"
	echo ""
	echo "Phase B full stderr (= for debugging):"
	cat "${PHASE_B_OUT}"
	PHASE_B_PASS=0
fi

# --- Final result ---
echo ""
echo "================================================================"
if [ "${PHASE_A_PASS}" -eq 1 ] && [ "${PHASE_B_PASS}" -eq 1 ]; then
	echo "SCENARIO TEST RESULT: ✓ PASS"
	echo "  - Phase A (before endTime ${ENDTIME_JST}): all ${PHASE_TOTAL} scripts proceeded"
	echo "  - Phase B (after  endTime ${ENDTIME_JST}): ${#GATED_SCRIPTS[@]} gated auto-stopped, ${#UNGATED_SCRIPTS[@]} ungated never gated"
	echo "================================================================"
	exit 0
else
	echo "SCENARIO TEST RESULT: ✗ FAIL"
	echo "  - Phase A pass: ${PHASE_A_PASS}"
	echo "  - Phase B pass: ${PHASE_B_PASS}"
	echo "================================================================"
	exit 1
fi
