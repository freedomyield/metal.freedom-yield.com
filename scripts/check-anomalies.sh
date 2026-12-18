#!/usr/bin/env bash
# Anomaly detector — runs every 5 min via cron.
# Compares current state vs a state file to dedup notifications (so we don't spam
# the same alert minute after minute).
#
# Detection rules:
#   - metalgo container not "running"
#     (no Caddy rule: no Caddy runs on the validator host since 2026-10-07)
#   - disk usedPercent > 85
#   - memory usedPercent > 95
#   - peer count < 10
#   - validator entry missing from getCurrentValidators (= dropped from consensus)
#   - period remaining: T-7 day / T-1 day / T-0 day / T-10min before endTime
#     (date-matched JST for the day-based three; second-precision for T-10min)
#   - public web URL (web host, behind edge CDN) /health non-200 — 1 回目で fail
#     したら 30 秒後に再確認。再確認でも fail なら web_incident を開き (push なし)、
#     origin 直接 probe (WEB_ORIGIN_IP) で cf_path / origin_or_path / unknown に
#     分類して診断を /var/log/anomalies-web-diag.log に残す。次の cron run でも
#     fail なら分類別の priority で push (≈5 分の持続 gate)、復旧 push は継続時間と
#     分類を載せる。docs/superpowers/specs/2026-09-24-web-probe-path-classification-design.md
#   - public /api/validator.json observedAt > 15 min stale (= push pipeline stuck)
#   - public site certificate (the one a visitor gets, from the edge CDN) with
#     < 7 days left, or whose end date cannot be read; and a front page (GET /)
#     that is not HTTP 200 or lacks "Freedom Yield". Checked only on runs where
#     /health is 200; abnormal on 2 consecutive runs -> one notice per reason,
#     then one recovery notice. docs/superpowers/specs/2026-12-16-uptime-move-design.md
#
# State file: /var/lib/freedom-yield/anomaly-state.json
#   {
#     "metalgo": "running",   ← last seen status
#     (a "caddy" key left in an older state file is ignored)
#     "disk":    "ok",        ← "ok" or "warn"
#     "memory":  "ok",
#     "peers":   "ok",
#     "web":     "ok",        ← web host(web 配信) の公開到達性 (warn = outage push 済)
#     "web_incident": null,   ← optional; open public-site incident
#                               {started_at, last_class, classes, runs, pushed}
#     "web_tls": null,        ← optional; certificate check (null / absent = fine)
#     "web_body": null,       ← optional; front-page body check, same shape:
#                               {started_at, runs, pushed: [reasons already notified]}
#                               reasons: web_tls expiring|unreadable,
#                               web_body token_missing|unreachable
#     "api_freshness": "ok",  ← validator.json の observedAt 鮮度
#     "validator_present": "yes",
#     "period_alert_sent": { "7": false, "1": false, "0": false, "10min": false }
#   }
#
# Alert cadence (JST date-matched, one-shot per cycle):
#   - T-7 day  default  : 1 週間前 heads-up
#   - T-1 day  default  : 前日 reminder
#   - T-0 day  default  : 当日 reminder (action 時刻は別途)
#   - T-10min  urgent   : 旧 stake 解放まで残り 10 分
# Rationale: the next period is registered only after endTime, when the old
# stake unlocks (docs/VALIDATOR_RENEWAL.md, the only procedure since the
# operator's decision of 2026-10-08), so that is the only moment the operator
# can act. Firing "urgent" alerts days earlier is false urgency.
#
# Env (side-effect boundary, C3 rollout 2026-08-06):
#   FY_STATE_DIR / ANOMALY_STATE_DIR
#       REQUIRED. One of the two MUST be set; there is deliberately no
#       fallback to the production default. See the guard below.
#   FY_LIVE=1
#       REQUIRED before any notify is delivered or any durable state write
#       lands. Anything else is a loud dry no-op printing one "DRY: would …"
#       line per suppressed effect. The cron env header carries it; tests
#       deliberately do not.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FYD_LIB="${ROOT}/scripts/lib/side-effects.sh"
if [ ! -r "$FYD_LIB" ]; then
  echo "[check-anomalies] FATAL: side-effects library not readable at $FYD_LIB" >&2
  exit 1
fi
# shellcheck source=scripts/lib/side-effects.sh
. "$FYD_LIB"

WEB_PROBE_LIB="${ROOT}/scripts/lib/web-probe.sh"
if [ ! -r "$WEB_PROBE_LIB" ]; then
  echo "[check-anomalies] FATAL: web-probe library not readable at $WEB_PROBE_LIB" >&2
  exit 1
fi
# shellcheck source=scripts/lib/web-probe.sh
. "$WEB_PROBE_LIB"

# -------- cycle-gate (= partial gate、 cycle-aware-notify only) --------
# Host monitoring (= metalgo / disk / memory / peers / web probe)
# always runs — those alerts are critical during cycle transitions too.
# Only cycle-related alerts (= validator_present transition + period_alert
# T-7 / T-1 / T-0 / T-10min) get suppressed when the gate is deferred.
# This prevents false-positive "validator dropped" alerts during the
# orchestrated transition window (= the EXPECTED_DROP heuristic at line
# 638-641 already softens these, but the gate gives a clean kill switch).
CYCLE_GATE_OK=1
CYCLE_GATE_SCRIPT="${ROOT}/scripts/cycle-gate.sh"
if [ ! -x "${CYCLE_GATE_SCRIPT}" ]; then
	CYCLE_GATE_OK=0
	echo "[check-anomalies] cycle-gate.sh missing or non-executable → cycle alerts suppressed (fail-closed)" >&2
elif ! "${CYCLE_GATE_SCRIPT}" --side-effect=cycle-aware-notify; then
	CYCLE_GATE_OK=0
	echo "[check-anomalies] deferred by cycle-gate → cycle-related alerts suppressed for this tick" >&2
fi
# --- state dir: fail-closed, deliberately NOT fyd_state_dir's default ------
# fyd_state_dir falls back to the production /var/lib/freedom-yield when
# nothing is set. This script must NOT: on 2026-06-24 a placeholder state dir
# turned the monitor into a silent no-op for days
# (docs/postmortems/2026-06-anomaly-monitoring-resume.md), and the opposite
# failure — a stray run silently adopting the production path — is the
# accident class scripts/lib/side-effects.sh exists to end. So the guard the
# postmortem installed stays, widened to accept the canonical FY_STATE_DIR
# alongside the legacy ANOMALY_STATE_DIR that the live cron env header sets.
# Resolution itself is delegated to the library so precedence is defined in
# exactly one place.
if [ -z "${FY_STATE_DIR:-}" ] && [ -z "${ANOMALY_STATE_DIR:-}" ]; then
  echo "[check-anomalies] FY_STATE_DIR (or legacy ANOMALY_STATE_DIR) is required" >&2
  exit 1
fi
STATE_DIR="$(fyd_state_dir anomaly)" || exit $?
STATE_FILE=$STATE_DIR/anomaly-state.json
STATUS_JSON="$ROOT/public/api/server-status.json"
VALIDATOR_JSON="$ROOT/public/api/validator.json"
NODE_ID="${NODE_ID:-NodeID-yyPvtQHTA4FZU5cJtjWZa7RVBpWU3i5v}"
METALGO_API="${METALGO_API:-http://localhost:9650}"

# === 4B.5.1: K-1 + K-2 gate thresholds (env overridable) ===================
MAX_AGE_SEC="${MAX_AGE_SEC:-600}"
FUTURE_SKEW_MAX_SEC="${FUTURE_SKEW_MAX_SEC:-60}"

# === 4B.5.1 K-1: input syntax + schema gate ================================
# Exit code:
#   2  STATUS_JSON missing / unreadable / invalid JSON / required fields missing / wrong type
# Side effects: stderr only; no state mutation; no notify call.
validate_status_json() {
  if [ ! -f "$STATUS_JSON" ]; then
    echo "[K-1] STATUS_JSON missing: $STATUS_JSON" >&2; return 2
  fi
  if [ ! -r "$STATUS_JSON" ]; then
    echo "[K-1] STATUS_JSON unreadable: $STATUS_JSON" >&2; return 2
  fi
  if ! jq empty "$STATUS_JSON" >/dev/null 2>&1; then
    echo "[K-1] STATUS_JSON not valid JSON" >&2; return 2
  fi
  if ! jq -e '
      (.observedAt|type=="string") and ((.observedAt|length)>0)
      and (.metalgo|type=="object")
      and (.metalgo.containerStatus|type=="string") and ((.metalgo.containerStatus|length)>0)
      and (.metalgo.peerCount|type=="number")
      and (.host.cpu.usedPercent|type=="number")
      and (.host.memory.usedPercent|type=="number")
      and (.host.disk.usedPercent|type=="number")
    ' "$STATUS_JSON" >/dev/null 2>&1; then
    echo "[K-1] STATUS_JSON missing required fields or wrong types" >&2; return 2
  fi
  return 0
}

# === 4B.5.1 K-2: freshness gate ============================================
# Spec (boundary):
#   - age = now_utc - observedAt_utc  (positive when input is in the past)
#   - accept iff:  -FUTURE_SKEW_MAX_SEC <= age <= MAX_AGE_SEC
#       i.e. age=MAX_AGE_SEC is ACCEPT, age=MAX_AGE_SEC+1 is REJECT
#            future_skew=FUTURE_SKEW_MAX_SEC is ACCEPT, +1 is REJECT
#   - parse failure → exit 2 (= input invalid)
#   - stale (age > MAX_AGE_SEC) or future skew (> FUTURE_SKEW_MAX_SEC) → exit 3
# Side effects: stderr only (logs computed age); no state mutation; no notify call.
validate_freshness() {
  local obs obs_epoch now age
  obs=$(jq -r '.observedAt' "$STATUS_JSON" 2>/dev/null)
  obs_epoch=$(date -u -d "$obs" +%s 2>/dev/null)
  if [ -z "$obs_epoch" ] || ! [[ "$obs_epoch" =~ ^[0-9]+$ ]]; then
    echo "[K-2] observedAt parse failed: '$obs'" >&2
    return 2
  fi
  now=$(date -u +%s)
  age=$(( now - obs_epoch ))
  echo "[K-2] age=${age}s (now=${now} obs_epoch=${obs_epoch} max=${MAX_AGE_SEC} skew_max=${FUTURE_SKEW_MAX_SEC})" >&2
  if [ "$age" -lt 0 ]; then
    local skew=$(( -age ))
    if [ "$skew" -gt "$FUTURE_SKEW_MAX_SEC" ]; then
      echo "[K-2] observedAt in future by ${skew}s > ${FUTURE_SKEW_MAX_SEC}s" >&2
      return 3
    fi
  elif [ "$age" -gt "$MAX_AGE_SEC" ]; then
    echo "[K-2] observedAt stale: age=${age}s > ${MAX_AGE_SEC}s" >&2
    return 3
  fi
  return 0
}

validate_status_json; K1RC=$?
if [ "$K1RC" -ne 0 ]; then exit "$K1RC"; fi
validate_freshness; K2RC=$?
if [ "$K2RC" -ne 0 ]; then exit "$K2RC"; fi

# === 4B.5.2 K-4: non-blocking flock + contention counter ===================
# Purpose: at most one check-anomalies.sh runs concurrently. A previous run
# still in flight (= e.g. slow curl waiting for metalgo) makes the next 5-min
# cron tick skip cleanly rather than pile up on the lock or trigger duplicate
# notifications. See docs/MONITORING_OPS.md §4 for design rationale.
#
# Exit codes:
#   0  lock acquired and (eventually) normal completion, OR contention skip
#   5  structural error: lock dir missing or lock file cannot be opened
#
# Side effects:
#   - Lock file is created on first open (= no operator pre-step needed
#     beyond the one-time lock-dir creation).
#   - Lock file is NEVER deleted by this script. flock holds the fd, not the
#     file entry. State init/reset MUST also leave the lock file in place.
#   - Contention counter is bumped on skip via a separately-locked write to
#     a counter file. Counter bump failure does NOT abort the main pipeline
#     (= observability is best-effort).
#
# The two defaults are derived from the RESOLVED state dir rather than being
# repeated as literals. In production STATE_DIR is /var/lib/freedom-yield, so
# both paths are byte-identical to what they were; anywhere else (a test that
# sandboxes the state dir but forgets these two) they now follow the sandbox
# instead of silently reaching into production.
LOCK_FILE="${ANOMALY_LOCK_FILE:-${STATE_DIR}/locks/check-anomalies.lock}"
LOCK_DIR="$(dirname "$LOCK_FILE")"
CONTENTION_COUNTER="${ANOMALY_CONTENTION_COUNTER:-${STATE_DIR}/anomaly-contention-counter}"

# A note on what is NOT wrapped in fyd_live_* below, and why. Two classes of
# write into $STATE_DIR stay ungated; each one carries an inline
# FYD-GATE(exempt-…) marker naming its class:
#   (a) flock backing files. flock needs a real fd held by THIS shell, so
#       there is nothing a function could gate; they carry no content, and
#       their directory must already exist or the run aborts with exit 5.
#   (b) mktemp scratch inside $STATE_DIR (ORIGINAL_STATE / CANDIDATE_STATE /
#       the candidate .swp / the counter tmp). The transition engine cannot
#       run at all without them, and every one is either promoted by a gated
#       rename or removed by the EXIT trap.
# Nothing else. Every DURABLE artefact — the state file, the missing marker,
# the quarantine dir, the delegator ledger, the counter — is gated, either by
# an fyd_live_* call or by an enclosing `if fyd_is_live` arm marked
# FYD-GATE(branch); tests/side-effects-callers/test-monitoring-side-effects.sh
# fails if a durable write appears without one.
# The primary defence for (a) and (b) is not FY_LIVE anyway: $STATE_DIR is
# fail-closed above, so a run that has not been pointed at an explicit
# directory dies before reaching any of them.
bump_contention_counter() {
  # Best-effort: failure to bump must NOT abort the cron's main job.
  local counter_lock="${CONTENTION_COUNTER}.lock"
  (
    # FYD-GATE(exempt-a): flock backing file, no content.
    if ! exec 8>"$counter_lock"; then
      echo "[K-4-COUNTER] cannot open counter lock $counter_lock; skipping bump" >&2
      exit 0
    fi
    if ! flock -w 2 8; then
      echo "[K-4-COUNTER] could not acquire counter lock within 2s; skipping bump" >&2
      exit 0
    fi
    local cur=0
    if [ -f "$CONTENTION_COUNTER" ]; then
      cur=$(cat "$CONTENTION_COUNTER" 2>/dev/null || echo 0)
      [[ "$cur" =~ ^[0-9]+$ ]] || cur=0
    fi
    local next=$(( cur + 1 ))
    # Atomic write of the counter value.
    local tmp
    # FYD-GATE(exempt-b): scratch; promoted by the gated rename below or removed.
    tmp=$(mktemp -p "$(dirname "$CONTENTION_COUNTER")" .counter.XXXXXX 2>/dev/null) || {
      echo "[K-4-COUNTER] mktemp failed for counter dir; skipping bump" >&2
      exit 0
    }
    printf '%s\n' "$next" > "$tmp"
    if ! fyd_is_live; then
      fyd_dry_note "bump the contention counter to ${next} at ${CONTENTION_COUNTER}"
      rm -f "$tmp"
      exit 0
    fi
    # FYD-GATE(branch): unreachable unless fyd_is_live succeeded just above.
    mv "$tmp" "$CONTENTION_COUNTER" 2>/dev/null \
      || { rm -f "$tmp"; echo "[K-4-COUNTER] rename to $CONTENTION_COUNTER failed; skipping bump" >&2; exit 0; }
  ) || true
}

if [ ! -d "$LOCK_DIR" ]; then
  echo "[K-4] lock dir missing: $LOCK_DIR (run anomaly-state-init.sh on a fresh host); exit 5" >&2
  exit 5
fi
# FYD-GATE(exempt-a): flock backing file, no content.
if ! exec 9>"$LOCK_FILE"; then
  echo "[K-4] cannot open lock file: $LOCK_FILE; exit 5" >&2
  exit 5
fi
if ! flock -n 9; then
  echo "[K-4-SKIP] previous run still holds lock ($LOCK_FILE); incrementing contention counter; exit 0" >&2
  bump_contention_counter
  exit 0
fi
echo "[K-4] lock acquired" >&2

# === 4B.5.2 K-3.5: state-file presence + schema validation + SHA-256 dedup ===
# See docs/MONITORING_OPS.md §5 for design rationale.
#
# Sub-cases and exit codes:
#   - state dir missing                         -> exit 5 (structural)
#   - state file missing, no missing-marker     -> create marker + best-effort notify + exit 7
#   - state file missing, marker present        -> stderr log only + exit 7
#   - state file invalid, new SHA-256           -> quarantine + best-effort notify + exit 4
#   - state file invalid, recurring SHA-256     -> stderr log only + exit 4
#
# Bootstrap is NOT auto-performed here. The operator runs
# scripts/anomaly-state-init.sh manually (= explicit, audited, single source
# of truth for baseline state). The cron's job is detection, not provisioning.
QUAR_DIR="${STATE_DIR}/quarantine"
MISSING_MARKER="${STATE_DIR}/.missing-notified.marker"

if [ ! -d "$STATE_DIR" ]; then
  echo "[K-3.5] state dir missing: $STATE_DIR (run anomaly-state-init.sh); exit 5" >&2
  exit 5
fi

if [ ! -f "$STATE_FILE" ]; then
  if [ -f "$MISSING_MARKER" ]; then
    echo "[K-3.5] state file still missing: $STATE_FILE (marker present, no new notify); exit 7" >&2
    exit 7
  fi
  # First detection — best-effort notify + create marker. Marker creation
  # and exit code do NOT depend on notify success.
  fyd_notify high "anomaly state file missing" \
    "$(printf 'state file が存在しません: %s\n対処: FY_LIVE=1 scripts/anomaly-state-init.sh --confirm --baseline-status=running を実行\n再消失時に再通知できるよう missing marker を %s に作成\n本 tick は K-3 transition 処理を行わず exit 7' \
       "$STATE_FILE" "$MISSING_MARKER")" \
    >/dev/null || true
  # Marker is durable record; notify result is independent. Gated in lock
  # step with the notify above so a dry tick can never leave a marker that
  # permanently suppresses the alert it never actually sent.
  fyd_live_write "the missing-state marker" "$MISSING_MARKER" </dev/null || true
  echo "[K-3.5] state file missing: $STATE_FILE (marker created at $MISSING_MARKER); exit 7" >&2
  exit 7
fi

# State file exists — validate. Compute SHA-256 first so a corruption that
# is structurally JSON but schema-noncompliant gets the same dedup treatment
# as a corruption that is not parseable.
quarantine_corrupt_state() {
  local reason="$1"
  local full_sha sha8 quar_target ts
  full_sha=$(sha256sum "$STATE_FILE" 2>/dev/null | awk '{print $1}')
  if [ -z "$full_sha" ] || [ ${#full_sha} -ne 64 ]; then
    echo "[K-3.5] sha256sum failed for $STATE_FILE; exit 4" >&2
    exit 4
  fi
  sha8="${full_sha:0:8}"
  quar_target="${QUAR_DIR}/${full_sha}"

  if [ -d "$quar_target" ]; then
    # Recurrence (= identical bytes already quarantined). No new artefact, no
    # new notify. Stderr only.
    echo "[K-3.5] state corruption recurrence (reason=${reason}, sha8=${sha8}, full=${full_sha:0:16}...); no new quarantine, no new notify; original preserved; exit 4" >&2
    exit 4
  fi

  # New corruption hash — create quarantine atomically (= mktemp dir, fill,
  # then rename to deterministic target). The whole artefact-creation block
  # is one FY_LIVE unit: gating only the final rename would still leave a
  # half-built .stage.XXXXXX directory inside the state dir on a dry tick.
  # The notify and the exit code below are deliberately OUTSIDE the branch so
  # a dry run walks exactly the same control flow (and prints the same
  # DRY: lines for what it would have sent) as a live one.
  if fyd_is_live; then
    # FYD-GATE(branch): inside the fyd_is_live arm above.
    mkdir -p "$QUAR_DIR" 2>/dev/null || {
      echo "[K-3.5] cannot create quarantine dir $QUAR_DIR; exit 4" >&2
      exit 4
    }
    local stage
    stage=$(mktemp -d -p "$QUAR_DIR" .stage.XXXXXX 2>/dev/null) || {
      echo "[K-3.5] mktemp -d failed in $QUAR_DIR; exit 4" >&2
      exit 4
    }
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    # FYD-GATE(exempt): $STATE_FILE is the SOURCE here; nothing is written to it.
    cp -p "$STATE_FILE" "${stage}/state.json" 2>/dev/null || true
    {
      echo "reason=${reason}"
      echo "first_seen_at_utc=${ts}"
      echo "state_file_path=${STATE_FILE}"
      echo "state_file_sha256=${full_sha}"
      echo "state_file_sha8=${sha8}"
      echo ""
      echo "--- first 400 bytes of corrupt state ---"
      head -c 400 "$STATE_FILE" 2>/dev/null
      echo ""
      echo ""
      echo "--- jq parse/schema attempt ---"
      jq -e . "$STATE_FILE" 2>&1 || true
    } > "${stage}/diag.txt"
    printf '%s\n' "$ts" > "${stage}/first-seen-at.txt"

    # FYD-GATE(branch): inside the fyd_is_live arm above.
    if ! mv "$stage" "$quar_target" 2>/dev/null; then
      rm -rf "$stage" 2>/dev/null || true
      echo "[K-3.5] rename of staged quarantine to ${quar_target} failed; exit 4" >&2
      exit 4
    fi
  else
    fyd_dry_note "quarantine ${STATE_FILE} (reason=${reason}, sha8=${sha8}) at ${quar_target}"
  fi

  # Best-effort notify. Result does NOT change exit code or the on-disk
  # preservation: the durable record is the quarantine dir.
  fyd_notify high "anomaly state corrupted (new hash)" \
    "$(printf 'state file が schema 不適合 (reason=%s, sha8=%s)\n元 file は変更せず保持\n診断 dir: %s\n対処: 診断確認後、 FY_LIVE=1 scripts/anomaly-state-init.sh --confirm --baseline-status=<value> [--clear-quarantine] で再初期化\n本 tick は K-3 transition 処理を行わず exit 4' \
       "$reason" "$sha8" "$quar_target")" \
    >/dev/null || true
  echo "[K-3.5] new corruption (reason=${reason}, sha8=${sha8}) quarantined at ${quar_target}; original preserved; exit 4" >&2
  exit 4
}

# JSON parse check.
if ! jq -e . "$STATE_FILE" >/dev/null 2>&1; then
  quarantine_corrupt_state "json-parse-fail"
fi

# Schema check: all required top-level fields with expected types.
if ! jq -e '
    def web_field_ok($reasons):
      . == null or (
        type == "object" and
        (.started_at|type=="number") and
        (.runs|type=="number" and . >= 1 and . == floor) and
        (.pushed|type=="array") and
        (.pushed|all(.[]; . as $r | $reasons|any(.[]; . == $r))));
    (.metalgo|type=="string") and
    (.disk|type=="string") and
    (.memory|type=="string") and
    (.peers|type=="string") and
    (.web|type=="string") and
    (.api_freshness|type=="string") and
    (.validator_present|type=="string") and
    (has("last_known_end_time")) and
    (has("delegator_count")) and
    (has("delegator_total_nmetal")) and
    (.period_alert_sent|type=="object") and
    (.period_alert_sent|has("7")) and
    (.period_alert_sent|has("1")) and
    (.period_alert_sent|has("0")) and
    (.period_alert_sent|has("10min")) and
    ((if has("web_incident") then .web_incident else null end) as $wi |
      ($wi == null) or (
        ($wi|type=="object") and
        ($wi.started_at|type=="number") and
        ($wi.last_class as $c | ["cf_path","origin_or_path","unknown"] | any(.[]; . == $c)) and
        ($wi.classes|type=="array") and
        ($wi.classes|all(.[]; type=="string")) and
        ($wi.runs|type=="number") and
        ($wi.pushed|type=="boolean"))) and
    ((if has("web_tls") then .web_tls else null end) | web_field_ok(["expiring","unreadable"])) and
    ((if has("web_body") then .web_body else null end) | web_field_ok(["token_missing","unreachable"]))
  ' "$STATE_FILE" >/dev/null 2>&1; then
  quarantine_corrupt_state "schema-mismatch"
fi
# K-3.5 PASS — state is parseable and schema-conformant.

# === 4B.5.2 K-3: candidate-state commit + retry classification =============
# Conceptual layers (kept distinct in code as well as in mind):
#   ORIGINAL_STATE      = byte-identical snapshot of $STATE_FILE at run start
#   CURRENT_OBSERVATION = derived from STATUS_JSON + RPC + web probe + clock
#   CANDIDATE_STATE     = working state; starts == ORIGINAL_STATE, only
#                         advances on notify success or pure observation
# Final commit: at most ONE atomic rename to $STATE_FILE per run.
# When canonical(CANDIDATE) == canonical(ORIGINAL) the rename is skipped
# entirely (mtime preserved). See docs/MONITORING_OPS.md §6.

# --- GLOBAL_RC priority helper -------------------------------------------
# Explicit priority hierarchy; avoids implicit numerical-max coupling so
# new codes added later can override the priority without surprises.
GLOBAL_RC=0
rc_priority_set() {
  local new="$1"
  case "$new" in
    8) GLOBAL_RC=8 ;;
    7) [ "$GLOBAL_RC" -lt 7 ] && GLOBAL_RC=7 ;;
    6) [ "$GLOBAL_RC" -lt 6 ] && GLOBAL_RC=6 ;;
    5) [ "$GLOBAL_RC" -lt 5 ] && GLOBAL_RC=5 ;;
    4) [ "$GLOBAL_RC" -lt 4 ] && GLOBAL_RC=4 ;;
    3) [ "$GLOBAL_RC" -lt 3 ] && GLOBAL_RC=3 ;;
    2) [ "$GLOBAL_RC" -lt 2 ] && GLOBAL_RC=2 ;;
    0) : ;;
    *) [ "$GLOBAL_RC" -lt "$new" ] && GLOBAL_RC="$new" ;;
  esac
}

# --- ORIGINAL_STATE + CANDIDATE_STATE materialisation --------------------
# FYD-GATE(exempt-b): scratch snapshot; removed by cleanup_k3 on EXIT.
ORIGINAL_STATE=$(mktemp -p "$STATE_DIR" .original.XXXXXX) || {
  echo "[K-3] mktemp ORIGINAL_STATE failed in $STATE_DIR" >&2
  exit 8
}
# FYD-GATE(exempt-b): scratch working copy; removed by cleanup_k3 on EXIT.
CANDIDATE_STATE=$(mktemp -p "$STATE_DIR" .candidate.XXXXXX) || {
  rm -f "$ORIGINAL_STATE"
  echo "[K-3] mktemp CANDIDATE_STATE failed in $STATE_DIR" >&2
  exit 8
}
cleanup_k3() {
  rm -f "$ORIGINAL_STATE" "$CANDIDATE_STATE" "${CANDIDATE_STATE}.swp" 2>/dev/null || true
  # Web-probe scratch (mktemp -d under TMPDIR, not the state dir; see the
  # web observation block). /dev/null is the "mktemp failed" sentinel.
  if [ -n "${WEB_PROBE_DIR:-}" ] && [ "${WEB_PROBE_DIR}" != /dev/null ] && [ -d "${WEB_PROBE_DIR}" ]; then
    rm -rf "${WEB_PROBE_DIR}" 2>/dev/null || true
  fi
}
trap cleanup_k3 EXIT
# FYD-GATE(exempt): $STATE_FILE is the SOURCE here; nothing is written to it.
if ! cp "$STATE_FILE" "$ORIGINAL_STATE"; then
  echo "[K-3] cp STATE_FILE -> ORIGINAL_STATE failed" >&2
  exit 8
fi
if ! cp "$ORIGINAL_STATE" "$CANDIDATE_STATE"; then
  echo "[K-3] cp ORIGINAL_STATE -> CANDIDATE_STATE failed" >&2
  exit 8
fi

# --- field accessors ------------------------------------------------------
# orig_get reads from the immutable snapshot; transitions always compare
# observations against ORIGINAL_STATE, never against CANDIDATE_STATE (= a
# notify-failed field stays at the original value, and the next decision
# in this run still treats it as "original").
orig_get() { jq -r "$1" "$ORIGINAL_STATE" 2>/dev/null; }

# candidate_set writes the candidate via mktemp-sibling + atomic rename.
# Failure here is treated as a state-write error (= rc 8) but does NOT
# abort the run; the cron continues to attempt subsequent transitions, and
# the final commit will fail or skip cleanly.
candidate_set() {
  local path="$1" val="$2"
  # FYD-GATE(exempt-b): sibling of the scratch candidate; never the live state.
  local tmp="${CANDIDATE_STATE}.swp"
  if ! jq "$path = $val" "$CANDIDATE_STATE" > "$tmp" 2>/dev/null; then
    echo "[K-3] candidate_set jq edit failed: path=$path" >&2
    rm -f "$tmp"
    rc_priority_set 8
    return 1
  fi
  if ! mv "$tmp" "$CANDIDATE_STATE" 2>/dev/null; then
    echo "[K-3] candidate_set rename failed: swp -> candidate" >&2
    rm -f "$tmp"
    rc_priority_set 8
    return 1
  fi
  return 0
}

# --- notify and state (spec 5.2: state moves only when fyd_notify returns 0) ---
# Every transition below is `if fyd_notify <prio> <title> <body>; then
# candidate_set …; fi`. fyd_notify (scripts/lib/side-effects.sh) returns 0 for a
# 204 or a notice kept in the spool (it is sent again later), and 2 only when
# it could not even be kept; then the candidate field stays at its ORIGINAL
# value and the next cron run re-detects the transition. A caller turning rc 0
# into a state transition is the case fyd_notify's contract names. Delivery is
# at-least-once: a duplicate is possible and is not suppressed here.
# fyd_notify counts in FYD_NOTIFY_LOST_COUNT (this shell, never inside $( … ));
# the run reads it once, before the final commit, and sets rc 6.

# === CURRENT_OBSERVATION extraction =====================================
OBS_METALGO=$(jq -r '.metalgo.containerStatus // "unknown"' "$STATUS_JSON")
OBS_DISK_PCT=$(jq -r '.host.disk.usedPercent // 0' "$STATUS_JSON")
OBS_DISK_TOTAL_KB=$(jq -r '.host.disk.totalKB // 0' "$STATUS_JSON")
OBS_DISK_USED_KB=$(jq -r '.host.disk.usedKB // 0' "$STATUS_JSON")
OBS_MEM_PCT=$(jq -r '.host.memory.usedPercent // 0' "$STATUS_JSON")
OBS_MEM_TOTAL_KB=$(jq -r '.host.memory.totalKB // 0' "$STATUS_JSON")
OBS_MEM_USED_KB=$(jq -r '.host.memory.usedKB // 0' "$STATUS_JSON")
OBS_PEERS=$(jq -r '.metalgo.peerCount // 0' "$STATUS_JSON")

kb_to_gb() { awk -v k="$1" 'BEGIN{printf "%.1f", k/1024/1024}'; }
kb_to_mb() { awk -v k="$1" 'BEGIN{printf "%.0f", k/1024}'; }

# === transition: metalgo (notify-gated) =================================
ORIG_METALGO=$(orig_get '.metalgo')
if [ "$OBS_METALGO" != "running" ] && [ "$ORIG_METALGO" = "running" ]; then
  body=$(printf 'コンテナ状態: %s\n対処:\n1) ssh -i ~/.ssh/<your_validator_host_key> root@VPS\n2) docker ps -a --filter label=com.docker.compose.service=metalgo (ID・名前・状態を確認。2 件以上なら start せず止めて確認)\n3) docker logs --tail 50 <2) の ID>\n4) docker start <2) の ID>\ncompose up は実行しない (別 NodeID になる。docs/DISASTER_RECOVERY.md 冒頭の警告)\n影響: validator が consensus から脱落しうる、uptime 評価値が低下' "$OBS_METALGO")
  if fyd_notify urgent "metalgo 停止" "$body"; then candidate_set '.metalgo' "\"$OBS_METALGO\""; fi
elif [ "$OBS_METALGO" = "running" ] && [ "$ORIG_METALGO" != "running" ]; then
  if fyd_notify default "metalgo 復旧" "コンテナが running に戻りました"; then candidate_set '.metalgo' "\"$OBS_METALGO\""; fi
fi

# === transition: disk (hysteresis: warn>85, ok<=80) =====================
DISK_INT=$(printf '%.0f' "$OBS_DISK_PCT" 2>/dev/null || echo 0)
ORIG_DISK=$(orig_get '.disk')
if [ "$DISK_INT" -gt 85 ] && [ "$ORIG_DISK" = "ok" ]; then
  DISK_TOTAL_GB=$(kb_to_gb "$OBS_DISK_TOTAL_KB")
  DISK_FREE_GB=$(kb_to_gb $(( OBS_DISK_TOTAL_KB - OBS_DISK_USED_KB )))
  body=$(printf '使用率: %s%% (空き %s GB / 全 %s GB)\n対処:\n1) docker ps --filter label=com.docker.compose.service=metalgo で ID 確認 → docker exec <ID> du -sh /data\n2) journalctl --vacuum-time=7d\n3) docker system prune\n影響: metalgo データ増加で chain 動作不能リスク' "$OBS_DISK_PCT" "$DISK_FREE_GB" "$DISK_TOTAL_GB")
  if fyd_notify high "ディスク 85% 超過" "$body"; then candidate_set '.disk' '"warn"'; fi
elif [ "$DISK_INT" -le 80 ] && [ "$ORIG_DISK" = "warn" ]; then
  if fyd_notify default "ディスク正常化" "ルート使用率 ${OBS_DISK_PCT}%"; then candidate_set '.disk' '"ok"'; fi
fi

# === transition: memory (hysteresis: warn>95, ok<=90) ===================
MEM_INT=$(printf '%.0f' "$OBS_MEM_PCT" 2>/dev/null || echo 0)
ORIG_MEM=$(orig_get '.memory')
if [ "$MEM_INT" -gt 95 ] && [ "$ORIG_MEM" = "ok" ]; then
  MEM_TOTAL_MB=$(kb_to_mb "$OBS_MEM_TOTAL_KB")
  MEM_FREE_MB=$(kb_to_mb $(( OBS_MEM_TOTAL_KB - OBS_MEM_USED_KB )))
  body=$(printf '使用率: %s%% (空き %s MB / 全 %s MB)\n対処:\n1) docker stats --no-stream\n2) 必要なら metalgo 再起動\n影響: OOM killer 発動でプロセス強制終了リスク' "$OBS_MEM_PCT" "$MEM_FREE_MB" "$MEM_TOTAL_MB")
  if fyd_notify high "メモリ 95% 超過" "$body"; then candidate_set '.memory' '"warn"'; fi
elif [ "$MEM_INT" -le 90 ] && [ "$ORIG_MEM" = "warn" ]; then
  if fyd_notify default "メモリ正常化" "メモリ使用率 ${OBS_MEM_PCT}%"; then candidate_set '.memory' '"ok"'; fi
fi

# === transition: peers (hysteresis: warn<10, ok>=50) ====================
ORIG_PEERS=$(orig_get '.peers')
if [ "${OBS_PEERS:-0}" -lt 10 ] && [ "$ORIG_PEERS" = "ok" ]; then
  body=$(printf '%s 接続(通常 100+)\n対処:\n1) ufw status で 9651/TCP open 確認\n2) docker ps -a --filter label=com.docker.compose.service=metalgo で ID 確認 → docker logs --tail 50 <ID>\n3) validator host ネットワーク疎通確認\n影響: validator が consensus 投票できない、uptime 評価値低下' "$OBS_PEERS")
  if fyd_notify high "ピア接続数低下" "$body"; then candidate_set '.peers' '"warn"'; fi
elif [ "${OBS_PEERS:-0}" -ge 50 ] && [ "$ORIG_PEERS" = "warn" ]; then
  if fyd_notify default "ピア接続数復旧" "${OBS_PEERS} 接続"; then candidate_set '.peers' '"ok"'; fi
fi

# === observation: web URL availability (probe + path classification) ===
# Design: docs/superpowers/specs/2026-09-24-web-probe-path-classification-design.md
# P_cf is what a visitor sees (through Cloudflare). If it fails while no web
# incident is open and .web is ok, it is re-probed once after
# WEB_REPROBE_SLEEP (30 s). If it is still failing, P_direct probes the
# origin directly (curl --resolve to WEB_ORIGIN_IP, supplied by the cron env
# and never committed) and the failure is classified (spec §3.2). A healthy
# run makes exactly one request. Probing, classification and text rendering
# live in scripts/lib/web-probe.sh; every side effect and every state change
# stays in this file.
WEB_URL="${WEB_URL:-https://metal.freedom-yield.com}"
WEB_ORIGIN_IP="${WEB_ORIGIN_IP:-}"
# Log defaults follow the RESOLVED state dir, like LOCK_FILE above: with the
# production state dir they are the /var/log files logrotate keeps 90 days
# (scripts/install-anomalies-logrotate.sh); with any other state dir — every
# test sandbox — they land beside that state instead of reaching into
# /var/log.
if [ "$STATE_DIR" = "$FYD_STATE_DIR_DEFAULT" ]; then
  WEB_LOG_DIR_DEFAULT=/var/log
else
  WEB_LOG_DIR_DEFAULT="$STATE_DIR"
fi
WEB_DIAG_LOG="${WEB_DIAG_LOG:-${WEB_LOG_DIR_DEFAULT}/anomalies-web-diag.log}"
WEB_BLIP_LOG="${WEB_BLIP_LOG:-${WEB_LOG_DIR_DEFAULT}/anomalies-web-blips.log}"
WEB_NOW=$(date +%s)
WEB_NOW_ISO=$(date -u -d "@${WEB_NOW}" +%Y-%m-%dT%H:%M:%SZ)

ORIG_WEB=$(orig_get '.web'); [ "$ORIG_WEB" = "null" ] && ORIG_WEB="ok"
ORIG_WI=$(orig_get '(.web_incident // empty) | tojson')
WI_OPEN=0; WI_STARTED=""; WI_RUNS=0; WI_PUSHED=false; WI_CLASSES='[]'; WI_LEGACY=0
if [ -n "$ORIG_WI" ]; then
  WI_OPEN=1
  WI_STARTED=$(printf '%s' "$ORIG_WI" | jq -r '.started_at')
  WI_RUNS=$(printf '%s' "$ORIG_WI" | jq -r '.runs')
  WI_PUSHED=$(printf '%s' "$ORIG_WI" | jq -r '.pushed')
  WI_CLASSES=$(printf '%s' "$ORIG_WI" | jq -c '.classes')
elif [ "$ORIG_WEB" = "warn" ]; then
  # .web=warn written before web_incident existed: an outage push already
  # went out, but its start is unknown. Treated as open + pushed (no second
  # outage push, no re-probe); see the transition block.
  WI_OPEN=1; WI_PUSHED=true; WI_LEGACY=1
fi

WEB_PROBE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/fy-web-probe.XXXXXX" 2>/dev/null) || WEB_PROBE_DIR=/dev/null
OBS_WEB_STATUS=$(web_probe "${WEB_PROBE_DIR}/cf1" "${WEB_URL}/health")
if [ "$OBS_WEB_STATUS" != "200" ] && [ "$WI_OPEN" = "0" ] && [ "$ORIG_WEB" = "ok" ]; then
  sleep "${WEB_REPROBE_SLEEP:-30}"
  OBS_WEB_STATUS=$(web_probe "${WEB_PROBE_DIR}/cf2" "${WEB_URL}/health")
fi

OBS_WEB_DIRECT=""
OBS_WEB_CLASS=""
if [ "$OBS_WEB_STATUS" != "200" ]; then
  OBS_WEB_DIRECT=skipped
  WEB_TRACE_IP=""
  if [ -n "$WEB_ORIGIN_IP" ]; then
    if WEB_RESOLVE=$(web_resolve_spec "$WEB_URL" "$WEB_ORIGIN_IP"); then
      WEB_TRACE_IP="$WEB_ORIGIN_IP"
      OBS_WEB_DIRECT=$(web_probe "${WEB_PROBE_DIR}/direct" "${WEB_URL}/health" "$WEB_RESOLVE")
    else
      echo "[web] WEB_ORIGIN_IP is not a dotted-quad IPv4 address; P_direct skipped" >&2
    fi
  fi
  OBS_WEB_CLASS=$(web_classify "$OBS_WEB_STATUS" "$OBS_WEB_DIRECT")
  web_mtr_capture "$WEB_TRACE_IP" "${WEB_PROBE_DIR}/mtr"

  WEB_CF_LAST="${WEB_PROBE_DIR}/cf1"
  [ -f "${WEB_PROBE_DIR}/cf2.w" ] && WEB_CF_LAST="${WEB_PROBE_DIR}/cf2"
  # remote_ip is stripped from both lines before they can reach a push body
  # (below): the diagnostics block above already captured the raw .w files
  # verbatim (host-only log), so nothing is lost there. P_direct's remote_ip
  # is WEB_ORIGIN_IP itself — the origin address the whole probe exists to
  # keep out of any public notice. P_cf's remote_ip gets the same
  # treatment rather than special-casing which of the two lines is "safe".
  WEB_CF_LINE=$(web_timing_line "$WEB_CF_LAST" | sed 's/ remote_ip=[^ ]*//')
  WEB_COLO=$(web_cf_colo "${WEB_CF_LAST}.h")
  if [ "$OBS_WEB_DIRECT" = "skipped" ]; then
    WEB_DIRECT_LINE='skipped (WEB_ORIGIN_IP 未設定 または IPv4 でない)'
  else
    WEB_DIRECT_LINE=$(web_timing_line "${WEB_PROBE_DIR}/direct" | sed 's/ remote_ip=[^ ]*//')
  fi

  # Diagnostics (spec §3.5): one block per failed observation. A write
  # failure is reported and never blocks the transition below.
  web_render_diag "$WEB_PROBE_DIR" "$OBS_WEB_CLASS" "$WEB_NOW_ISO" "$OBS_WEB_DIRECT" \
    | fyd_live_write --append "the web-probe diagnostics block" "$WEB_DIAG_LOG" \
    || echo "[web] diagnostics append to ${WEB_DIAG_LOG} failed; transition continues" >&2
fi

# === transition: web (notify-gated, persistence-gated) ==================
# Spec §3.4. The outage push fires on the SECOND consecutive failed run,
# never the first, so a path blip shorter than one cron interval is logged
# (blip log + diagnostics) but never pages. .web keeps its meaning — "warn"
# only once an outage push was delivered — and, like .web, the incident's
# `pushed` flag advances only on a successful notify (K-3). started_at /
# runs / classes / last_class are observations and advance unconditionally.
WEB_CLASSES_CSV=$(printf '%s' "$WI_CLASSES" | jq -r 'join(",")' 2>/dev/null)
web_append_blip() {  # <pushed: true|false>
  web_render_blip_line "$WI_STARTED" "$WEB_NOW" "$WEB_CLASSES_CSV" "$1" \
    | fyd_live_write --append "the web incident blip-log line" "$WEB_BLIP_LOG" \
    || echo "[web] blip-log append to ${WEB_BLIP_LOG} failed; transition continues" >&2
}
if [ "$OBS_WEB_STATUS" = "200" ]; then
  if [ "$WI_OPEN" = "1" ] && [ "$WI_PUSHED" = "true" ]; then
    if [ "$WI_LEGACY" = "1" ]; then
      WEB_DUR_TXT='不明 (旧形式の state から継続)'
      WEB_CLASS_TXT='-'
    else
      WEB_DUR_TXT="約 $(web_duration_min $((WEB_NOW - WI_STARTED))) 分 (5 分刻みの観測)"
      WEB_CLASS_TXT=$(web_class_labels_csv "$WEB_CLASSES_CSV")
    fi
    body=$(printf 'GET %s/health -> 200 OK\n継続: %s\n観測した分類: %s\n診断: %s' \
      "$WEB_URL" "$WEB_DUR_TXT" "$WEB_CLASS_TXT" "$WEB_DIAG_LOG")
    if fyd_notify default "公開サイト復旧" "$body"; then
      candidate_set '.web' '"ok"'
      if [ "$WI_LEGACY" = "0" ]; then
        # Blip line only after the recovery push is delivered: a failed push
        # keeps the incident open and the next run retries, and writing the
        # line now would duplicate it then.
        web_append_blip true
        candidate_set '.web_incident' 'null'
      fi
    fi
  elif [ "$WI_OPEN" = "1" ]; then
    # Outlived the 30 s re-probe but not a whole cron interval: log, no push.
    web_append_blip false
    candidate_set '.web_incident' 'null'
  fi
elif [ "$WI_LEGACY" = "1" ]; then
  # Legacy .web=warn: the outage push already went out; stay silent, as the
  # old code did for "already warn". Diagnostics above are still captured.
  :
elif [ "$WI_OPEN" = "0" ]; then
  # First failed run (after the re-probe): open the incident, no push.
  candidate_set '.web_incident' "$(jq -cn --argjson s "$WEB_NOW" --arg c "$OBS_WEB_CLASS" \
    '{started_at: $s, last_class: $c, classes: [$c], runs: 1, pushed: false}')"
else
  WEB_PUSHED_NEXT="$WI_PUSHED"
  if [ "$WI_PUSHED" != "true" ]; then
    case "$OBS_WEB_CLASS" in
      cf_path)
        WEB_PRIO=default
        WEB_TITLE='公開サイト: Cloudflare 経路で失敗継続 (origin は正常)'
        WEB_ACTION=$'対処:\n1) Cloudflare の status page で 上の cf-ray の colo の障害有無を確認\n2) origin は直接確認で 200 のため web host 側の作業は不要\n影響: Cloudflare 経由の閲覧者が到達できない可能性、validator は無事'
        ;;
      *)
        WEB_PRIO=high
        WEB_TITLE='公開サイトが応答しない (5 分以上継続)'
        WEB_ACTION=$'対処:\n1) web host に SSH してログ確認\n2) docker ps | grep caddy-static\n3) systemctl status nginx\n4) tail /var/log/nginx/error.log\n影響: 閲覧者がサイトに到達不能な可能性、validator は無事'
        ;;
    esac
    body=$(printf '分類: %s\n継続: 約 %s 分 (5 分刻みの観測)\nCloudflare 経由: %s\ncf-ray colo: %s\norigin 直接: %s\n診断: %s の "=== web-diag %s" ブロック\n%s' \
      "$(web_class_label "$OBS_WEB_CLASS")" "$(web_duration_min $((WEB_NOW - WI_STARTED)))" \
      "$WEB_CF_LINE" "$WEB_COLO" "$WEB_DIRECT_LINE" "$WEB_DIAG_LOG" "$WEB_NOW_ISO" "$WEB_ACTION")
    if fyd_notify "$WEB_PRIO" "$WEB_TITLE" "$body"; then
      WEB_PUSHED_NEXT=true
      candidate_set '.web' '"warn"'
    fi
  fi
  candidate_set '.web_incident' "$(jq -cn --argjson s "$WI_STARTED" --arg c "$OBS_WEB_CLASS" \
    --argjson cl "$WI_CLASSES" --argjson r "$((WI_RUNS + 1))" --argjson p "$WEB_PUSHED_NEXT" \
    '{started_at: $s, last_class: $c, classes: (if any($cl[]; . == $c) then $cl else $cl + [$c] end), runs: $r, pushed: $p}')"
fi

# === transition: web_tls / web_body (certificate + front page, /health-gated) ===
# Spec 2026-12-16-uptime-move-design.md section 4. Only on runs where /health
# is 200 (a /health outage is the web incident's job; that run fetches nothing
# and moves neither field). Both fields share one transition, web_field_move:
# the first abnormal run opens the field silently, the second consecutive one
# notifies once per reason, a healthy run closes it (one recovery notice when
# a notice had been sent). started_at / runs are observations and advance even
# when the notice cannot be sent; `pushed` only grows when fyd_notify returns 0
# (K-3). Unreadable / unreachable count as abnormal, never as healthy.
web_field_title() {  # <field> <reason> <end epoch|"">
  local left
  case "$2" in
    expiring)
      left=$(($3 - WEB_NOW))
      if [ "$left" -le 0 ]; then
        echo '公開サイトの証明書が期限切れ'
      else
        echo "公開サイトの証明書が残り $((left / 86400)) 日"
      fi
      ;;
    unreadable) echo '公開サイトの証明書の期限を読めない' ;;
    token_missing) echo "公開サイトの本文に「${WEB_BODY_TOKEN}」が無い" ;;
    *) echo '公開サイトのトップページを取れない' ;;
  esac
}
web_field_body() {  # <reason> <started_at> <end epoch|"">
  local since fact action effect
  since="$(web_duration_min $((WEB_NOW - $2)))"
  case "$1" in
    expiring)
      fact="証明書の終わり: $(date -u -d "@$3" +%Y-%m-%dT%H:%M:%SZ) (訪問者が受け取る証明書。しきい値は $((WEB_TLS_MIN_SECONDS / 86400)) 日)"
      action=$'1) edge CDN の証明書の画面で、公開サイトの証明書の状態と自動更新を確認\n2) 更新が止まっていれば、edge CDN 側で再発行\n3) それでも直らなければ web host の証明書も確認'
      effect='期限が切れると、閲覧者のブラウザに警告が出てサイトが見られなくなる (validator 本体は無事)'
      ;;
    unreadable)
      fact='証明書の終わりの日を読めなかった (TLS の接続が失敗、または日付を読み取れない)'
      action=$'1) edge CDN の証明書の画面で、公開サイトの証明書の状態を確認\n2) 手元から openssl s_client -servername <サイト> -connect <サイト>:443 を実行して応答を確認\n3) 接続できなければ、公開サイトが落ちていないか (/health の知らせ) も見る'
      effect='証明書の期限切れを見張れていない。切れていれば閲覧者のブラウザに警告が出る (validator 本体は無事)'
      ;;
    token_missing)
      fact="トップページは 200 だが、本文に「${WEB_BODY_TOKEN}」が無い"
      action=$'1) 公開サイトのトップページを開き、中身が想定のページか確認\n2) edge CDN が別のページ (停止の案内など) を返していないか確認\n3) 直近の公開 (push-to-web-host) のログを確認'
      effect='閲覧者に別のページ・壊れたページが見えている可能性 (validator 本体は無事)'
      ;;
    *)
      fact='トップページを取れない (HTTP が 200 でない、または接続の失敗)。/health は 200'
      action=$'1) 公開サイトのトップページを開いて応答を確認\n2) edge CDN の画面で、公開サイトの設定と障害を確認\n3) web host の配信 (公開サイトの container・ログ) を確認'
      effect='閲覧者がトップページを見られない可能性 (validator 本体は無事)'
      ;;
  esac
  printf '%s\nGET %s/ (継続: 約 %s 分 / 5 分刻みの観測)\n対処:\n%s\n影響: %s' "$fact" "$WEB_URL" "$since" "$action" "$effect"
}
web_field_move() {  # <field> <reason|""> <end epoch|"">
  local f="$1" reason="$2" end="${3:-}" cur runs started pushed has_reason title body label
  case "$f" in
    web_tls) label='証明書' ;;
    *) label='本文' ;;
  esac
  cur=$(orig_get "(.${f} // empty) | tojson")
  if [ -z "$reason" ]; then
    [ -n "$cur" ] || return 0
    if [ "$(printf '%s' "$cur" | jq -r '.pushed | length')" -eq 0 ]; then
      candidate_set ".${f}" 'null'
    else
      body=$(printf '公開サイトの%s は正常に戻りました\nGET %s/ で確認\n継続: 約 %s 分 (5 分刻みの観測)' \
        "$label" "$WEB_URL" "$(web_duration_min $((WEB_NOW - $(printf '%s' "$cur" | jq -r '.started_at'))))")
      if fyd_notify default "公開サイトの${label} 正常化" "$body"; then candidate_set ".${f}" 'null'; fi
    fi
    return 0
  fi
  if [ -z "$cur" ]; then
    candidate_set ".${f}" "$(jq -cn --argjson s "$WEB_NOW" '{started_at: $s, runs: 1, pushed: []}')"
    return 0
  fi
  started=$(printf '%s' "$cur" | jq -r '.started_at')
  runs=$(($(printf '%s' "$cur" | jq -r '.runs') + 1))
  pushed=$(printf '%s' "$cur" | jq -c '.pushed')
  has_reason=$(printf '%s' "$pushed" | jq -r --arg r "$reason" 'any(.[]; . == $r)')
  if [ "$runs" -ge 2 ] && [ "$has_reason" != "true" ]; then
    title=$(web_field_title "$f" "$reason" "$end")
    body=$(web_field_body "$reason" "$started" "$end")
    if fyd_notify high "$title" "$body"; then
      pushed=$(printf '%s' "$pushed" | jq -c --arg r "$reason" '. + [$r]')
    fi
  fi
  candidate_set ".${f}" "$(jq -cn --argjson s "$started" --argjson r "$runs" --argjson p "$pushed" \
    '{started_at: $s, runs: $r, pushed: $p}')"
}
if [ "$OBS_WEB_STATUS" = "200" ]; then
  case "$WEB_URL" in
    https://*)
      OBS_TLS_END=$(web_tls_end_epoch "$WEB_URL") || OBS_TLS_END=""
      OBS_TLS_REASON=$(web_tls_reason "$OBS_TLS_END" "$WEB_NOW")
      web_field_move web_tls "$OBS_TLS_REASON" "$OBS_TLS_END"
      ;;
    *)
      echo "[web] WEB_URL is not https; certificate check skipped, web_tls unchanged" >&2
      ;;
  esac
  OBS_BODY_REASON=$(web_body_reason "$WEB_URL" "$WEB_PROBE_DIR")
  web_field_move web_body "$OBS_BODY_REASON" ""
fi

# === transition: api_freshness (= push pipeline health, web-gated) ======
# R11: this used to only alert on STALE (observedAt too old) and stayed
# completely silent when /api/validator.json itself was missing,
# unreachable, or unparseable while the site root (/health) was still
# healthy — a strictly worse failure (the push pipeline isn't just behind,
# the public feed can't be read at all) that produced zero alert. The
# "broken" branch below closes that gap: any HTTP-error / curl-failure /
# invalid-JSON / missing-or-unparseable-observedAt outcome is now treated
# as api_freshness="warn" too (reusing the existing state value — no
# schema change), gated the same way (fires once on ok->broken, silent on
# repeat, recovers only once a genuinely fresh, valid observedAt is read).
ORIG_FRESH=$(orig_get '.api_freshness'); [ "$ORIG_FRESH" = "null" ] && ORIG_FRESH="ok"
# Blip-mitigation (mirrors the web_probe idiom above): a single fetch of the
# uncached/DYNAMIC /api/validator.json origin (behind Cloudflare) occasionally
# spikes to several seconds and times out (curl rc=28 -> HTTP 000), which is a
# transient blip that self-recovers on the next cron run — not a real outage.
# So fetch once; only if the first read yields no observedAt AND the prior
# state was healthy do we re-fetch once after a short sleep, and decide on the
# SECOND result. Genuine sustained breakage fails both attempts and still
# fires exactly one ok->broken alert; only single-request blips are absorbed.
# The re-probe cost lives on the failure path only (a healthy first read
# returns immediately with no sleep). Timeout raised 10s->20s: the measured
# origin spike was ~7.6s, so 10s was too tight.
fresh_fetch() {
  local tmp
  tmp=$(mktemp "${TMPDIR:-/tmp}/check-anomalies.XXXXXX")
  PUBLIC_HTTP_CODE=$(curl -sS -o "$tmp" -w '%{http_code}' --max-time 20 "${WEB_URL}/api/validator.json" 2>/dev/null)
  PUBLIC_CURL_RC=$?
  PUBLIC_OBS=""
  if [ "$PUBLIC_CURL_RC" -eq 0 ] && [ "$PUBLIC_HTTP_CODE" = "200" ]; then
    PUBLIC_OBS=$(jq -r '.observedAt // empty' "$tmp" 2>/dev/null)
  fi
  rm -f "$tmp"
}
if [ "$OBS_WEB_STATUS" = "200" ]; then
  fresh_fetch
  if [ -z "$PUBLIC_OBS" ] && [ "$ORIG_FRESH" = "ok" ]; then
    sleep "${FRESH_REPROBE_SLEEP:-10}"
    fresh_fetch
  fi

  PUBLIC_OBS_EPOCH=0
  if [ -n "$PUBLIC_OBS" ]; then
    PUBLIC_OBS_EPOCH=$(date -d "$PUBLIC_OBS" +%s 2>/dev/null || echo 0)
  fi

  if [ "$PUBLIC_OBS_EPOCH" -gt 0 ]; then
    AGE_MIN=$(( ($(date +%s) - PUBLIC_OBS_EPOCH) / 60 ))
    if [ "$AGE_MIN" -gt 15 ] && [ "$ORIG_FRESH" = "ok" ]; then
      body=$(printf '公開 validator.json の observedAt が %s 分前\n(%s)\n通常は 5 分以内に更新される\n対処:\n1) /var/log/node-info.log を確認(直近の cron 実行履歴)\n2) <deploy_user> で手動 push を試す:\n   sudo -u <deploy_user> bash scripts/push-to-web-host.sh validator.json\n3) web host の <deploy_home>/.ssh/authorized_keys / receive-metal-push 確認\n影響: 閲覧者が古い stake / uptime / 残期間を見続ける(validator 本体は無事)' "$AGE_MIN" "$PUBLIC_OBS")
      if fyd_notify high "API freshness 異常 (push 経路停止?)" "$body"; then candidate_set '.api_freshness' '"warn"'; fi
    elif [ "$AGE_MIN" -le 10 ] && [ "$ORIG_FRESH" = "warn" ]; then
      if fyd_notify default "API freshness 回復" "validator.json は ${AGE_MIN} 分前に更新済"; then candidate_set '.api_freshness' '"ok"'; fi
    fi
  elif [ "$ORIG_FRESH" = "ok" ]; then
    # Endpoint itself is broken (curl failure / non-200 / invalid JSON /
    # missing or unparseable observedAt) even though /health is 200. This
    # is worse than "stale" and must not stay silent.
    body=$(printf 'GET %s/api/validator.json -> HTTP %s (curl rc=%s)\n本文から observedAt を取得できない(欠落 or 不正 JSON)\n対処:\n1) web host で curl -sS %s/api/validator.json | jq . を実行し実体を確認\n2) 直近の push (scripts/push-to-web-host.sh) のログ確認\n影響: 閲覧者に公開 API が破損した状態で見える(validator 本体は無事)' "$WEB_URL" "${PUBLIC_HTTP_CODE:-000}" "$PUBLIC_CURL_RC" "$WEB_URL")
    if fyd_notify high "API freshness 異常 (endpoint 破損)" "$body"; then candidate_set '.api_freshness' '"warn"'; fi
  fi
fi

# === RPC: getCurrentValidators with RPC-failure guard ===================
# Pre-K-3 the script used // 0 // "0" defaults that silently fabricated an
# "all delegators left + endTime gone" observation when the RPC failed —
# a false-positive source. Under K-3 we explicitly detect RPC failure and
# skip the validator/delegator/period transitions for the run, leaving
# those candidate fields at their ORIGINAL_STATE values.
# nodeIDs filter is REQUIRED (not just optimization): per
# reference_metalgo_api_quirks, .delegators[] is omitted from the RPC
# response unless the request is filtered by nodeIDs. T-B2-20260701
# needs .delegators[].{txID,weight,endTime} to populate the delegator
# lifecycle events feed for anchor observations_branch.
VALIDATOR_RESP=$(curl -sS -X POST -H 'content-type:application/json' --max-time 5 \
  --data "$(jq -nc --arg id "$NODE_ID" '{jsonrpc:"2.0",id:1,method:"platform.getCurrentValidators",params:{nodeIDs:[$id]}}')" \
  "${METALGO_API}/ext/bc/P" 2>/dev/null)

RPC_VALID=1
if [ -z "$VALIDATOR_RESP" ] \
   || ! echo "$VALIDATOR_RESP" | jq -e '.result.validators' >/dev/null 2>&1; then
  RPC_VALID=0
  echo "[K-3] metalgo getCurrentValidators empty/unparseable; skipping validator/delegator/period transitions (= candidate fields unchanged)" >&2
fi

if [ "$RPC_VALID" = "1" ]; then
  OBS_VALIDATOR_END=$(echo "$VALIDATOR_RESP" \
    | jq -r --arg id "$NODE_ID" '.result.validators[]? | select(.nodeID == $id) | .endTime // empty' \
    | head -1)
  OBS_DELEGATOR_COUNT=$(echo "$VALIDATOR_RESP" \
    | jq -r --arg id "$NODE_ID" '.result.validators[]? | select(.nodeID == $id) | .delegatorCount // "0"' \
    | head -1)
  OBS_DELEGATOR_TOTAL_NMETAL=$(echo "$VALIDATOR_RESP" \
    | jq -r --arg id "$NODE_ID" '.result.validators[]? | select(.nodeID == $id) | .delegatorWeight // "0"' \
    | head -1)
  OBS_DELEGATOR_COUNT="${OBS_DELEGATOR_COUNT:-0}"
  OBS_DELEGATOR_TOTAL_NMETAL="${OBS_DELEGATOR_TOTAL_NMETAL:-0}"
  OBS_DELEGATOR_TOTAL_METAL=$(awk -v n="$OBS_DELEGATOR_TOTAL_NMETAL" 'BEGIN{printf "%.4f", n/1e9}' | sed -E 's/\.?0+$//')

  # Delegator snapshot (= per-tx_id list) for T-B2-20260701 event feed.
  # Feeds anchor observations_branch.delegator_lifecycle_events_in_cycle_observed
  # via gen-anchor-source.sh reading /var/lib/freedom-yield/delegator-events.jsonl.
  OBS_DELEGATORS_JSON=$(echo "$VALIDATOR_RESP" \
    | jq -c --arg id "$NODE_ID" '[.result.validators[]? | select(.nodeID == $id) | .delegators[]? | {tx_id: .txID, weight_nmetal: (.weight | tostring), end_time: (.endTime | tostring)}]' \
    2>/dev/null || echo '[]')
  [ -z "$OBS_DELEGATORS_JSON" ] && OBS_DELEGATORS_JSON='[]'

  # === transition: delegator_count + delegator_total_nmetal (paired) ===
  # Two fields advance atomically (= either both move to OBS or both stay
  # at ORIGINAL). First-observation case (ORIG == null) is a bootstrap
  # observation — no notify, candidate gets OBS for both fields.
  ORIG_DC=$(orig_get '.delegator_count')
  if [ "$ORIG_DC" = "null" ]; then
    candidate_set '.delegator_count' "$OBS_DELEGATOR_COUNT"
    candidate_set '.delegator_total_nmetal' "$OBS_DELEGATOR_TOTAL_NMETAL"
    # T-B2 bootstrap: seed the delegator_snapshot without emitting events
    # (= no baseline to diff against).
    candidate_set '.delegator_snapshot' "$OBS_DELEGATORS_JSON"
  elif [ "$ORIG_DC" != "$OBS_DELEGATOR_COUNT" ]; then
    # T-B2-20260701: emit lifecycle events into
    # ${DELEGATOR_EVENTS_LOG:-/var/lib/freedom-yield/delegator-events.jsonl}
    # for each added / removed delegator. Consumed by
    # gen-anchor-source.sh at anchor time.
    ORIG_DELEGATORS_JSON="$(orig_get '.delegator_snapshot')"
    case "$ORIG_DELEGATORS_JSON" in
      ""|null) ORIG_DELEGATORS_JSON='[]' ;;
    esac
    # Default derived from the resolved state dir (identical to the old
    # literal in production, sandbox-following everywhere else).
    DELEGATOR_EVENTS_LOG="${DELEGATOR_EVENTS_LOG:-${STATE_DIR}/delegator-events.jsonl}"
    NOW_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    NOW_EPOCH="$(date +%s)"

    # ADDED = current tx_ids − prev tx_ids
    ADDED_JSON="$(jq -cn --argjson cur "$OBS_DELEGATORS_JSON" --argjson prev "$ORIG_DELEGATORS_JSON" \
      '($prev | map(.tx_id)) as $pt | [$cur[] | select(.tx_id as $t | ($pt | index($t)) | not)]' 2>/dev/null || echo '[]')"
    # REMOVED = prev tx_ids − current tx_ids (retains original weight_nmetal + end_time)
    REMOVED_JSON="$(jq -cn --argjson cur "$OBS_DELEGATORS_JSON" --argjson prev "$ORIG_DELEGATORS_JSON" \
      '($cur | map(.tx_id)) as $ct | [$prev[] | select(.tx_id as $t | ($ct | index($t)) | not)]' 2>/dev/null || echo '[]')"

    # Append events append-only. Fail-open on log write error (= alert path
    # remains authoritative; missing event log is a follow-up finding, not
    # a broadcast blocker).
    # Rendered first, appended only when non-empty: an empty event set must
    # leave the ledger exactly as it was (not even create it), which is what
    # the previous per-line `[ -n "$line" ] && … >>` loop achieved.
    if [ -w "$(dirname "$DELEGATOR_EVENTS_LOG")" ] || [ -w "$DELEGATOR_EVENTS_LOG" ]; then
      # started events
      STARTED_LINES="$(echo "$ADDED_JSON" | jq -cr --arg at "$NOW_ISO" --argjson epoch "$NOW_EPOCH" \
        '.[] | {event_type:"started", observed_at:$at, observed_epoch:$epoch, delegator_tx_id:.tx_id, weight_nmetal:.weight_nmetal, observed_end_time:.end_time}' \
        2>/dev/null | grep -v '^$' || true)"
      if [ -n "$STARTED_LINES" ]; then
        printf '%s\n' "$STARTED_LINES" \
          | fyd_live_write --append "delegator 'started' lifecycle events" "$DELEGATOR_EVENTS_LOG"
      fi
      # ended events (actual_end_cause_observed = "unknown" for MVP; refine later)
      ENDED_LINES="$(echo "$REMOVED_JSON" | jq -cr --arg at "$NOW_ISO" --argjson epoch "$NOW_EPOCH" \
        '.[] | {event_type:"ended", observed_at:$at, observed_epoch:$epoch, delegator_tx_id:.tx_id, weight_nmetal:.weight_nmetal, actual_end_cause_observed:"unknown"}' \
        2>/dev/null | grep -v '^$' || true)"
      if [ -n "$ENDED_LINES" ]; then
        printf '%s\n' "$ENDED_LINES" \
          | fyd_live_write --append "delegator 'ended' lifecycle events" "$DELEGATOR_EVENTS_LOG"
      fi
    fi
    # Update snapshot regardless of log write outcome so next tick diffs
    # against the correct baseline.
    candidate_set '.delegator_snapshot' "$OBS_DELEGATORS_JSON"

    SELF_STAKE=$(jq -r '.stake.self // 0' "$VALIDATOR_JSON" 2>/dev/null)
    # Delegation capacity. Metal caps total weight at max_weight = 5 × self,
    # so the receivable ceiling is 4 × self.
    CAPACITY_METAL=$(awk -v s="$SELF_STAKE" 'BEGIN{printf "%.4f", s*4}' | sed -E 's/\.?0+$//')
    TOTAL_WEIGHT_METAL=$(awk -v s="$SELF_STAKE" -v d="$OBS_DELEGATOR_TOTAL_METAL" 'BEGIN{printf "%.4f", s+d}' | sed -E 's/\.?0+$//')
    # Cumulative-over-ceiling line.
    #
    # It replaces the pre-2026-08-06 pair of lines
    #     受入額: <received> METAL
    #     自己 stake: <self> METAL / 受入枠 <cap> METAL
    # whose slash had a DIFFERENT quantity on each side — numerator self
    # stake, denominator the delegation ceiling — so it read as a ratio while
    # being none, and the number that actually belongs over that denominator
    # (cumulative received) sat stranded on the line above. Operator reported
    # it from a live push on 2026-08-06. Self stake is still useful context,
    # so it stays, on its own line, as a standalone quantity.
    #
    # 2026-08-10 (operator mock): the push deliberately DIVERGES from
    # scripts/daily-status.sh here. daily-status.sh is a digest read at rest
    # and keeps the full "受入: X / Y METAL (残枠 Z)" form; this is a phone
    # push read in two seconds, so it drops the label, the unit and — in the
    # normal case — the head-room, leaving a bare ratio. The head-room is not
    # information the push loses: it is Y − X, both of which are on the line.
    # 満枠 keeps its marker because "cannot receive any more" is an operational
    # branch, not an arithmetic one, and must be visible without comparing two
    # numbers.
    #
    # No division anywhere here, so no divide-by-zero: the head-room is a
    # subtraction, clamped at 0 by awk so an over-cap reading (not possible
    # on-chain, but not worth rendering as a negative if it ever happened)
    # degrades to the 満枠 branch instead of printing a negative.
    REMAIN_METAL=$(awk -v s="$SELF_STAKE" -v r="$OBS_DELEGATOR_TOTAL_METAL" 'BEGIN{v=s*4-r; if(v<0)v=0; printf "%.4f", v}' | sed -E 's/\.?0+$//')
    if awk -v v="$REMAIN_METAL" 'BEGIN{exit !(v+0<=0.0001)}'; then
      DELEG_LINE="${OBS_DELEGATOR_TOTAL_METAL} / ${CAPACITY_METAL} 🔒 満枠"
    else
      DELEG_LINE="${OBS_DELEGATOR_TOTAL_METAL} / ${CAPACITY_METAL}"
    fi

    # --- how much moved THIS time (2026-08-10) --------------------------
    # The push used to say "+1 件" and nothing about the amount, so the one
    # number the operator actually wants — what that delegation was worth —
    # could only be recovered by remembering the previous cumulative and
    # subtracting. The old cumulative was already in state; it was simply
    # never read back.
    #
    # BASELINE SEMANTICS: delegator_count and delegator_total_nmetal are
    # committed together, and only when the notify succeeded (see the two
    # candidate_set pairs below). So the baseline is "the last state we
    # managed to tell the operator about", and the delta is "what changed
    # since the last delivered push" — which is the right thing to print even
    # when a push was missed, because the missed amount is then folded in
    # rather than lost.
    #
    # LABEL IS CHOSEN BY THE SIGN OF THE AMOUNT, NOT BY THE COUNT. The two are
    # independent: a tick can add a delegator while a larger one expires (count
    # up, amount down) or drop one while a larger one starts (count down,
    # amount up). Labelling by count would then print a number that moved the
    # other way. Labelling by amount is always true, needs no third word, and
    # never renders "新規 -589" — the magnitude is absolute by construction
    # (awk takes |v|), so no minus sign can reach the body.
    #
    # OMITTED, NEVER ZERO OR UNKNOWN:
    #   - baseline absent / not a number (state predates the field, or was
    #     hand-edited) → no line, rather than presenting the whole cumulative
    #     as if it had just arrived. `| numbers` is the type gate; null, a
    #     string and a missing key all yield the empty string.
    #   - |delta| rounds to 0 at the shared %.4f precision → no line. A dust
    #     move is not worth a line, and "新規 0" would be actively confusing.
    #   A real 0 baseline (first delegator ever) is NOT this case: the delta
    #   genuinely equals the cumulative, both numbers are printed one above
    #   the other, and they agree.
    #
    # DELTA_BLOCK carries its own trailing newline so the body format can
    # splice it in with %s%s and collapse to nothing when absent — no blank
    # line, no separate format string to keep in step.
    #
    # WHEN COUNT AND AMOUNT POINT OPPOSITE WAYS, THE TITLE KEEPS THE COUNT.
    # The title states the count and stays as it is — "+1 件受入" is literally
    # true, and rewriting it would swap a lie about the amount for a lie about
    # the count; the body is what resolves the contradiction (the 差引 prefix
    # below). The notice carries no tag or emoji override any more, so nothing
    # but the title and the body can say "up" while the net moved down.
    #
    # The 差引 prefix exists because "+1 件" above "離脱 589" otherwise reads
    # as "and separately, 589 left" — the line never said it was a NET
    # figure. It is added only on the contradicting ticks, so the ordinary
    # push keeps exactly the two words the operator approved.
    #
    # This is not a rare same-tick coincidence. A swap that leaves the count
    # unchanged is not notified at all (the `ORIG_DC != OBS` gate above), so
    # its movement is never committed and folds into the NEXT push — meaning
    # a large departure followed later by a small arrival reaches this branch
    # in two ordinary steps. Cycle boundaries cluster expiries, so this
    # validator will meet it.
    ORIG_DTN=$(orig_get '.delegator_total_nmetal | numbers')
    DELTA_BLOCK=""
    if [ -n "$ORIG_DTN" ]; then
      DELTA_MAG=$(awk -v a="$OBS_DELEGATOR_TOTAL_NMETAL" -v b="$ORIG_DTN" 'BEGIN{v=(a-b)/1e9; if(v<0)v=-v; printf "%.4f", v}' | sed -E 's/\.?0+$//')
      DELTA_DIR=$(awk -v a="$OBS_DELEGATOR_TOTAL_NMETAL" -v b="$ORIG_DTN" 'BEGIN{print ((a-b)<0) ? "離脱" : "新規"}')
      if [ "$DELTA_MAG" != "0" ]; then
        DELTA_NET_PREFIX=""
        if [ "${DELTA_DIR:-}" = "離脱" ] && [ "$OBS_DELEGATOR_COUNT" -gt "${ORIG_DC:-0}" ]; then
          # count up, amount down → name it net.
          DELTA_NET_PREFIX="差引 "
        elif [ "${DELTA_DIR:-}" = "新規" ] && [ "$OBS_DELEGATOR_COUNT" -lt "${ORIG_DC:-0}" ]; then
          # count down, amount up → name it net.
          DELTA_NET_PREFIX="差引 "
        fi
        DELTA_BLOCK="${DELTA_NET_PREFIX}${DELTA_DIR} ${DELTA_MAG}"$'\n'
      fi
    fi
    if [ "$OBS_DELEGATOR_COUNT" -gt "${ORIG_DC:-0}" ]; then
      DIFF=$((OBS_DELEGATOR_COUNT - ORIG_DC))
      body=$(printf '+%s 件、合計 %s 件\n%s%s\n自己 stake: %s METAL\n総 weight: %s METAL (self + delegators)' "$DIFF" "$OBS_DELEGATOR_COUNT" "$DELTA_BLOCK" "$DELEG_LINE" "$SELF_STAKE" "$TOTAL_WEIGHT_METAL")
      # Good news: keep priority high (= must not be missed).
      if fyd_notify high "Delegation +${DIFF} 件受入 (合計 ${OBS_DELEGATOR_COUNT} 件)" "$body"; then
        candidate_set '.delegator_count' "$OBS_DELEGATOR_COUNT"
        candidate_set '.delegator_total_nmetal' "$OBS_DELEGATOR_TOTAL_NMETAL"
      fi
    else
      DIFF=$((ORIG_DC - OBS_DELEGATOR_COUNT))
      # `--` is load-bearing: this format string starts with a literal '-', and
      # without the terminator bash's printf reads it as an option, dies with
      # "printf: -%: invalid option" and substitutes an EMPTY body. That is not
      # hypothetical — it is what this notification has done since the initial
      # commit, so every "Delegation -N 件離脱" push ever sent carried a title
      # and nothing else. Found 2026-08-06 while adding the body assertions
      # below (departures are rare enough that nobody had seen one recently).
      body=$(printf -- '-%s 件、合計 %s 件\n%s%s\n自己 stake: %s METAL\n総 weight: %s METAL (self + delegators)\n期間満了か途中解除、explorer で確認:\nhttps://explorer.metalblockchain.org/validators/%s' "$DIFF" "$OBS_DELEGATOR_COUNT" "$DELTA_BLOCK" "$DELEG_LINE" "$SELF_STAKE" "$TOTAL_WEIGHT_METAL" "$NODE_ID")
      if fyd_notify default "Delegation -${DIFF} 件離脱 (合計 ${OBS_DELEGATOR_COUNT} 件)" "$body"; then
        candidate_set '.delegator_count' "$OBS_DELEGATOR_COUNT"
        candidate_set '.delegator_total_nmetal' "$OBS_DELEGATOR_TOTAL_NMETAL"
      fi
    fi
  fi
  # T-B2-20260701 backfill: when delegator_count is unchanged but the
  # stored snapshot doesn't reflect current tx_ids (= field freshly added,
  # or first tick after nodeIDs-filter RPC upgrade populated .delegators[]),
  # sync the snapshot. Canonical-form compare so jq whitespace doesn't
  # trigger spurious updates.
  CURR_SNAP="$(orig_get '.delegator_snapshot')"
  case "$CURR_SNAP" in ""|null) CURR_SNAP='[]' ;; esac
  if [ "$(printf '%s' "$CURR_SNAP" | jq -cS . 2>/dev/null)" != "$(printf '%s' "$OBS_DELEGATORS_JSON" | jq -cS . 2>/dev/null)" ]; then
    candidate_set '.delegator_snapshot' "$OBS_DELEGATORS_JSON"
  fi
  # else: ORIG_DC == OBS, no transition, candidate unchanged (= original).

  # === transition: validator_present + tracking last_known_end_time ===
  # cycle-gate wrap: skip cycle-related notifies when gate is deferred.
  # See top-of-file CYCLE_GATE_OK initialization for rationale.
  if [ "${CYCLE_GATE_OK}" = "1" ]; then
  ORIG_VAL=$(orig_get '.validator_present')
  ORIG_LAST_END=$(orig_get '.last_known_end_time')
  if [ -z "$OBS_VALIDATOR_END" ] || [ "$OBS_VALIDATOR_END" = "null" ]; then
    if [ "$ORIG_VAL" = "yes" ]; then
      NOW=$(date +%s)
      EXPECTED_DROP="no"
      if [ -n "$ORIG_LAST_END" ] && [ "$ORIG_LAST_END" != "null" ] \
         && [ "$NOW" -ge "$((ORIG_LAST_END - 60))" ]; then
        EXPECTED_DROP="yes"
      fi
      if [ "$EXPECTED_DROP" = "yes" ]; then
        END_HUMAN=$(TZ=Asia/Tokyo date -d "@$ORIG_LAST_END" '+%m/%d %H:%M JST')
        body=$(printf 'NodeID: %s\n旧 endTime (%s) を予定通り通過、validator entry が current から外れました。\n再 AddValidator tx 発行までの一時的 gap です(月次サイクルの想定挙動)。\nDR drill は不要。renewal 進行中なら継続してください。' "$NODE_ID" "$END_HUMAN")
        if fyd_notify default "期間終了を確認" "$body"; then candidate_set '.validator_present' '"no"'; fi
      else
        body=$(printf 'NodeID: %s\nplatform.getCurrentValidators から消失\n※ 期間切れではない時点での消失 = 不時の事象\n原因の可能性:\n1) ネットワーク到達不能 → ufw + validator host 確認\n2) staker key 破損 → DR drill 実施\n影響: 全 stake が P-Chain に解放、報酬累積停止' "$NODE_ID")
        if fyd_notify urgent "Validator が予期せず脱落" "$body"; then candidate_set '.validator_present' '"no"'; fi
      fi
    fi
  else
    if [ "$ORIG_VAL" = "no" ]; then
      if fyd_notify default "Validator 再登録確認" "$NODE_ID が current validators に存在"; then candidate_set '.validator_present' '"yes"'; fi
    fi
    # Pure tracking — updated unconditionally when validator is present.
    # No notify gate; the field is an observation, not a transition.
    candidate_set '.last_known_end_time' "$OBS_VALIDATOR_END"

    # === period deadline thresholds ====================================
    NOW=$(date +%s)
    SECONDS_LEFT=$(( OBS_VALIDATOR_END - NOW ))
    DAYS_LEFT=$(( SECONDS_LEFT / 86400 ))

    # Period boundary observation: reset per-period flags as a unit when a
    # new period has started. No notify (= internal state advancement based
    # on the observed period). When DAYS_LEFT <= 14, flags are left to
    # advance via individual T-N transitions.
    if [ "$DAYS_LEFT" -gt 14 ]; then
      candidate_set '.period_alert_sent' '{"7":false,"1":false,"0":false,"10min":false}'
    fi

    END_DATETIME_JP=$(TZ=Asia/Tokyo date -d "@$OBS_VALIDATOR_END" '+%m/%d %H:%M JST')
    END_TIME_JP=$(TZ=Asia/Tokyo date -d "@$OBS_VALIDATOR_END" '+%H:%M JST')
    END_DATE_JST=$(TZ=Asia/Tokyo date -d "@$OBS_VALIDATOR_END" '+%Y-%m-%d')
    DAY_BEFORE_JST=$(TZ=Asia/Tokyo date -d "@$((OBS_VALIDATOR_END - 86400))" '+%Y-%m-%d')
    WEEK_BEFORE_JST=$(TZ=Asia/Tokyo date -d "@$((OBS_VALIDATOR_END - 7*86400))" '+%Y-%m-%d')
    T_MINUS_10_JP=$(TZ=Asia/Tokyo date -d "@$((OBS_VALIDATOR_END - 600))" '+%H:%M JST')
    TODAY_JST=$(TZ=Asia/Tokyo date '+%Y-%m-%d')

    # T-7 day
    T7_SENT=$(orig_get '.period_alert_sent["7"]')
    if [ "$TODAY_JST" = "$WEEK_BEFORE_JST" ] && [ "$T7_SENT" != "true" ]; then
      body=$(printf '終了予定: %s\n来週の同時刻が期限。今週中に次回 duration(default = 月次 ~30 日)と stake 額を確定。\n参照: docs/VALIDATOR_RENEWAL.md\n影響: なし、heads-up のみ' "$END_DATETIME_JP")
      if fyd_notify default "期間終了 1 週間前" "$body"; then candidate_set '.period_alert_sent["7"]' 'true'; fi
    fi
    # T-1 day
    T1_SENT=$(orig_get '.period_alert_sent["1"]')
    if [ "$TODAY_JST" = "$DAY_BEFORE_JST" ] && [ "$T1_SENT" != "true" ]; then
      body=$(printf '終了予定: 明日 %s\n明日の %s 直後に旧 stake が P-Chain FREE に解放 → AddValidator tx を発行。\n本日中の準備:\n- Metal Wallet web で Wallet 2 ロード確認\n- BLS PoP / NodeID を docs/VALIDATOR_RENEWAL.md と照合\n- stake 額・duration 確定' "$END_DATETIME_JP" "$END_TIME_JP")
      if fyd_notify default "期間終了 前日" "$body"; then candidate_set '.period_alert_sent["1"]' 'true'; fi
    fi
    # T-0 day
    T0_SENT=$(orig_get '.period_alert_sent["0"]')
    if [ "$TODAY_JST" = "$END_DATE_JST" ] && [ "$DAYS_LEFT" -ge 0 ] && [ "$T0_SENT" != "true" ]; then
      body=$(printf '終了予定: 本日 %s\n%s 直後に旧 stake 解放 → AddValidator tx を発行。\n10 分前(%s 頃)に urgent 通知を再送します。\n本日中の準備:\n- Metal Wallet web を開いて Wallet 2 ロード\n- docs/VALIDATOR_RENEWAL.md Step 2 の値をコピー可能な状態に' "$END_DATETIME_JP" "$END_TIME_JP" "$T_MINUS_10_JP")
      if fyd_notify default "本日 期間終了予定" "$body"; then candidate_set '.period_alert_sent["0"]' 'true'; fi
    fi
    # T-10min
    T10MIN_SENT=$(orig_get '.period_alert_sent["10min"]')
    if [ "$SECONDS_LEFT" -le 600 ] && [ "$SECONDS_LEFT" -gt -1800 ] && [ "$T10MIN_SENT" != "true" ]; then
      MIN_LEFT=$(( SECONDS_LEFT / 60 ))
      [ "$MIN_LEFT" -lt 0 ] && MIN_LEFT=0
      body=$(printf '旧 endTime: %s(残 約 %d 分)\nMetal Wallet web を開いて Wallet 2 ロード:\n1) Available (P) が新 stake 額に届いていることを目視\n2) Start Time = 発行時 epoch + 600\n3) End Time = Start Time + 2,592,000(30 日)\n4) Stake 額 / Fee 3.0%% を再確認\n5) tx broadcast → explorer で Committed 確認\n参照: docs/VALIDATOR_RENEWAL.md Step 2' "$END_DATETIME_JP" "$MIN_LEFT")
      if fyd_notify urgent "旧 stake 解放まで 10 分" "$body"; then candidate_set '.period_alert_sent["10min"]' 'true'; fi
    fi
  fi
  fi  # end: if CYCLE_GATE_OK == 1 (= validator_present + period_alert wrap)
fi

# === notices that could not even be kept → rc 6 (once, at the end) =====
# FYD_NOTIFY_LOST_COUNT is the count fyd_notify keeps in this shell (rc 2 or
# 64 per call). Those transitions did not advance the candidate (above).
if [ "${FYD_NOTIFY_LOST_COUNT:-0}" -gt 0 ]; then
  rc_priority_set 6
fi

# === final atomic commit (= ≤ 1 per run, skipped when no change) ========
# Canonical (= sorted-keys) JSON compare. Equal → no on-disk write, no
# mtime change. Different → mktemp + sync + atomic rename + sync dir.
# Best-effort durable (= POSIX rename is atomic for concurrent readers;
# durability across crashes depends on kernel/fs and is not advertised).
#
# FY_LIVE gates the commit, in lock step with the notifies that authorised
# each candidate field. This is the pairing scripts/lib/side-effects.sh's
# CONTRACT calls out by name: fyd_notify's rc 0 means "the operator has been
# told (or the notice is kept to be sent)", and a dry rc 0 must therefore NOT be recorded — otherwise a
# tick that lost FY_LIVE=1 would persist "already notified" for an alert
# nobody received, and the alert would never fire again.
ORIG_CANON=$(jq -S . "$ORIGINAL_STATE")
CAND_CANON=$(jq -S . "$CANDIDATE_STATE")
if [ "$ORIG_CANON" = "$CAND_CANON" ]; then
  echo "[K-3] candidate == original (canonical); no commit, mtime preserved" >&2
elif ! fyd_is_live; then
  fyd_dry_note "commit the advanced anomaly state to ${STATE_FILE}"
else
  COMMIT_TMP=$(mktemp -p "$STATE_DIR" .state.commit.XXXXXX 2>/dev/null) || {
    rc_priority_set 8
    echo "[K-3] mktemp for commit failed in $STATE_DIR; original preserved" >&2
    exit "$GLOBAL_RC"
  }
  if ! cp "$CANDIDATE_STATE" "$COMMIT_TMP"; then
    rm -f "$COMMIT_TMP"
    rc_priority_set 8
    echo "[K-3] cp candidate -> commit tmp failed; original preserved" >&2
    exit "$GLOBAL_RC"
  fi
  sync "$COMMIT_TMP" 2>/dev/null || true
  # FYD-GATE(branch): the enclosing elif proved fyd_is_live.
  if ! mv "$COMMIT_TMP" "$STATE_FILE"; then
    rm -f "$COMMIT_TMP"
    rc_priority_set 8
    echo "[K-3] atomic rename failed; original preserved" >&2
    exit "$GLOBAL_RC"
  fi
  # FYD-GATE(branch): the enclosing elif proved fyd_is_live.
  chmod 0644 "$STATE_FILE" 2>/dev/null || true
  sync "$STATE_DIR" 2>/dev/null || true
  echo "[K-3] committed candidate to $STATE_FILE" >&2
fi

exit "$GLOBAL_RC"
