#!/usr/bin/env bash
# tests/install-web-host-sig-allowlist/test-install-web-host-sig-allowlist.sh
# Scenario tests for scripts/install-web-host-sig-allowlist.sh (local
# SKIP_SSH mode) — no real host is ever contacted.
#
# CHAIN: none — pure local file editing via SKIP_SSH=1 WRAPPER_FILE=<path>,
# the same convention tests/install-web-host-static-deploy-key already
# exercises for that script. PRIME_DIRECTIVE: safe (no SSH, no broadcast).
#
# Background (2026-08-06): this script used to ADD `anchor-source.json.sig`,
# `anchor-receipt.json.sig`, and `identity.json.sig` to the web host
# receive-wrapper allowlist. None of the three has ever had a legitimate
# reason to be pushed over that path: the first two have no producer
# anywhere in the repo (no script ever signs either file), and the third
# (identity.json.sig) genuinely exists but is git-deploy owned — the same
# architectural pattern as anchor-source.json — so push-to-web-host.sh's
# sender allowlist has never carried it either. The script was flipped to
# do the OPPOSITE: remove all three tokens if a prior run ever added them,
# independently (not assuming they stayed contiguous), idempotently.
#
# Usage:
#   bash tests/install-web-host-sig-allowlist/test-install-web-host-sig-allowlist.sh
#
# Exit codes:
#   0  all cases PASS
#   1  any case FAILED

set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "${DIR}/../.." && pwd)"
INSTALLER="${REPO}/scripts/install-web-host-sig-allowlist.sh"

[ -f "$INSTALLER" ] || { echo "FATAL: installer not found at $INSTALLER" >&2; exit 1; }

# shellcheck source=../lib/assert.sh
. "$REPO/tests/lib/assert.sh"
. "$REPO/tests/lib/tmpdir-guard.sh"
ok(){ t_pass "$1"; }
no(){ t_fail "$1"; }

WORK=""; cleanup(){ [ -n "${WORK}" ] && tg_remove_tmpdir "$WORK"; }; trap cleanup EXIT
WORK="$(tg_make_tmpdir install-web-host-sig-allowlist)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }

run(){ SKIP_SSH=1 WRAPPER_FILE="$1" bash "$INSTALLER"; }
any_sig_token_present(){ grep -qE '(anchor-source\.json\.sig|anchor-receipt\.json\.sig|identity\.json\.sig)[|)]' "$1"; }

# ---- extract the REAL remote heredoc body (verbatim, not reimplemented) ----
# Same technique as tests/install-web-host-anchor-source-allowlist's suite:
# the heredoc's one hardcoded WRAPPER= line is swapped for an env-supplied
# guard; every other byte is exactly what ships to the web host.
REMOTE_SCRIPT="${WORK}/remote-heredoc-body.sh"
awk '/<<.REMOTE_EOF./{flag=1;next} /^REMOTE_EOF$/{flag=0} flag' "$INSTALLER" \
	| sed 's#^WRAPPER=/home/deploy/bin/receive-metal-push$#: "${WRAPPER:?WRAPPER must be set by the test harness}"#' \
	> "$REMOTE_SCRIPT"
if [ ! -s "$REMOTE_SCRIPT" ]; then
	echo "FATAL: could not extract the remote heredoc body from $INSTALLER (delimiter renamed/moved?)" >&2
	exit 1
fi
if grep -qF 'WRAPPER=/home/deploy/bin/receive-metal-push' "$REMOTE_SCRIPT"; then
	echo "FATAL: hardcoded WRAPPER= line survived extraction — env override would be silently ignored" >&2
	exit 1
fi
run_remote(){ WRAPPER="$1" bash "$REMOTE_SCRIPT"; }

echo "================================================================"
echo "install-web-host-sig-allowlist.sh — scenario tests"
echo "================================================================"

echo "[T1] all three tokens, contiguous mid-list (matches the pre-2026-08-06 add-installer's exact insert shape), all removed"
W="${WORK}/t1.sh"
cat > "$W" <<'EOF'
case "$1" in
  anchor-source.json.sig|anchor-receipt.json.sig|identity.json.sig|validator.json|peer-geo.json)
    exit 0
    ;;
esac
EOF
OUT="$(run "$W")"; RC=$?
if [ "$RC" = 0 ] && ! any_sig_token_present "$W" && grep -q 'validator.json|peer-geo.json' "$W"; then
	ok "T1 all three tokens removed, siblings intact"
else
	no "T1 (rc=$RC); wrapper now: $(cat "$W" 2>/dev/null)"
fi
echo "$OUT" | grep -q 'OK: .sig allowlist entries removed' && ok "T1 success message printed" || no "T1 success message missing"

echo "[T2] three tokens scattered (not contiguous), one at end-of-list -- each removed independently"
W="${WORK}/t2.sh"
cat > "$W" <<'EOF'
case "$1" in
  validator.json|anchor-source.json.sig|peer-geo.json|identity.json.sig|anchor-receipt.json.sig)
    exit 0
    ;;
esac
EOF
run "$W" >/dev/null; RC=$?
if [ "$RC" = 0 ] && ! any_sig_token_present "$W" && grep -qE '^\s*validator\.json\|peer-geo\.json\)' "$W"; then
	ok "T2 scattered tokens all removed, siblings intact"
else
	no "T2 (rc=$RC); wrapper now: $(cat "$W" 2>/dev/null)"
fi

echo "[T3] only ONE of the three tokens present -- removed without disturbing siblings"
W="${WORK}/t3.sh"
cat > "$W" <<'EOF'
case "$1" in
  validator.json|identity.json.sig|peer-geo.json)
    exit 0
    ;;
esac
EOF
run "$W" >/dev/null; RC=$?
if [ "$RC" = 0 ] && ! grep -qE 'identity\.json\.sig[|)]' "$W" && grep -q 'validator.json|peer-geo.json' "$W"; then
	ok "T3 single present token removed cleanly"
else
	no "T3 (rc=$RC); wrapper now: $(cat "$W" 2>/dev/null)"
fi

echo "[T4] idempotent: none present -> no-op, exit 0, file byte-identical"
W="${WORK}/t4.sh"
cat > "$W" <<'EOF'
case "$1" in
  validator.json|peer-geo.json)
    exit 0
    ;;
esac
EOF
BEFORE="$(cat "$W")"
OUT="$(run "$W")"; RC=$?
AFTER="$(cat "$W")"
[ "$RC" = 0 ] && ok "T4 exit 0 when absent" || no "T4 exit code (rc=$RC)"
[ "$BEFORE" = "$AFTER" ] && ok "T4 file unchanged when tokens absent" || no "T4 file was modified despite absence"
echo "$OUT" | grep -q 'nothing to remove' && ok "T4 no-op message printed" || no "T4 no-op message missing"

echo "[T5] the flat anchor-source.json token (distinct, handled by the OTHER installer) is left untouched"
W="${WORK}/t5.sh"
cat > "$W" <<'EOF'
case "$1" in
  validator.json|anchor-source.json)
    exit 0
    ;;
esac
EOF
BEFORE="$(cat "$W")"
run "$W" >/dev/null; RC=$?
AFTER="$(cat "$W")"
[ "$RC" = 0 ] && [ "$BEFORE" = "$AFTER" ] \
	&& ok "T5 flat anchor-source.json left untouched (out of this installer's scope)" \
	|| no "T5 (rc=$RC) — flat token was disturbed or exit nonzero: $AFTER"

echo "[T6] a backup is written whenever a change is made, none when it's a no-op"
W="${WORK}/t6.sh"
cat > "$W" <<'EOF'
case "$1" in
  validator.json|identity.json.sig)
    exit 0
    ;;
esac
EOF
run "$W" >/dev/null
ls "${WORK}"/t6.sh.bak-* >/dev/null 2>&1 && ok "T6 backup written on change" || no "T6 no backup found after change"

W="${WORK}/t6b.sh"
cat > "$W" <<'EOF'
case "$1" in
  validator.json)
    exit 0
    ;;
esac
EOF
run "$W" >/dev/null
if ls "${WORK}"/t6b.sh.bak-* >/dev/null 2>&1; then no "T6b unexpected backup on no-op"; else ok "T6b no backup on no-op"; fi

echo "[T7] unrelated entries elsewhere in the wrapper survive verbatim"
W="${WORK}/t7.sh"
cat > "$W" <<'EOF'
#!/bin/bash
# co-tenant note: do not touch peer-geo.json handling below
case "$1" in
  anchor-source.json.sig|anchor-receipt.json.sig|identity.json.sig|validator.json|peer-geo.json|node-health-recent.json)
    dest="/home/cronuser/metal/api/$1"
    ;;
  *)
    echo "rejected" >&2
    exit 1
    ;;
esac
EOF
run "$W" >/dev/null
grep -q 'validator.json|peer-geo.json|node-health-recent.json' "$W" \
	&& grep -q 'co-tenant note: do not touch peer-geo.json handling below' "$W" \
	&& grep -q 'echo "rejected" >&2' "$W" \
	&& ok "T7 unrelated lines/entries survive verbatim" \
	|| no "T7 unrelated content was disturbed: $(cat "$W")"

echo "[T8] resulting wrapper is still syntactically valid bash"
W="${WORK}/t8.sh"
cat > "$W" <<'EOF'
#!/bin/bash
case "$1" in
  anchor-source.json.sig|anchor-receipt.json.sig|identity.json.sig|validator.json)
    exit 0
    ;;
esac
EOF
run "$W" >/dev/null
bash -n "$W" && ok "T8 wrapper still parses as valid bash" || no "T8 wrapper is now invalid bash"

echo "[T9] missing wrapper file fails closed (exit 4), no crash"
if run "${WORK}/does-not-exist.sh" >/dev/null 2>&1; then
	no "T9 missing wrapper should fail, not succeed"
else
	RC=$?
	[ "$RC" = 4 ] && ok "T9 missing wrapper fails closed with exit 4" || no "T9 wrong exit code (rc=$RC, want 4)"
fi

echo "[T10] SKIP_SSH=1 without WRAPPER_FILE fails closed (parameter-expansion guard)"
if SKIP_SSH=1 bash "$INSTALLER" >/dev/null 2>&1; then
	no "T10 should fail without WRAPPER_FILE"
else
	ok "T10 fails closed without WRAPPER_FILE"
fi

# =============================================================================
# T11: REGRESSION GUARD — review round 1's third finding, ported to this
# installer too. The old `bash -n "$WRAPPER" && echo "syntax OK"` never
# gated anything (bash -n's failure was simply discarded), so a wrapper
# left syntactically broken by the edit still reported success and exited
# 0 -- while it is the web host's SSH forced command. Fixture is already
# missing its closing `esac` before this installer ever touches it
# (isolates "does the gate fire and recover" from whether this narrow,
# single-token-per-substitution sed can itself ever produce a syntax
# error). Both paths MUST: exit 6, and restore byte-for-byte from backup.
# =============================================================================
echo "[T11] regression: syntax-gate actually gates (restore + exit 6), both paths"
BROKEN_CONTENT='case "$1" in
  anchor-source.json.sig|validator.json)
    exit 0
    ;;'

W_LOCAL="${WORK}/t11-local.sh"
printf '%s\n' "$BROKEN_CONTENT" > "$W_LOCAL"
LOCAL_ORIG="$(cat "$W_LOCAL")"
LOCAL_OUT="$(run "$W_LOCAL" 2>&1)"; LOCAL_RC=$?
LOCAL_AFTER="$(cat "$W_LOCAL")"

W_REMOTE="${WORK}/t11-remote.sh"
printf '%s\n' "$BROKEN_CONTENT" > "$W_REMOTE"
REMOTE_ORIG="$(cat "$W_REMOTE")"
REMOTE_OUT="$(run_remote "$W_REMOTE" 2>&1)"; REMOTE_RC=$?
REMOTE_AFTER="$(cat "$W_REMOTE")"

[ "$LOCAL_RC" = 6 ] && ok "T11 local: exits 6 on a broken wrapper" || no "T11 local: expected exit 6, got $LOCAL_RC"
[ "$REMOTE_RC" = 6 ] && ok "T11 remote: exits 6 on a broken wrapper" || no "T11 remote: expected exit 6, got $REMOTE_RC"
echo "$LOCAL_OUT" | grep -q 'restoring from backup' && ok "T11 local: reports the restore" || no "T11 local: missing restore report"
echo "$REMOTE_OUT" | grep -q 'restoring from backup' && ok "T11 remote: reports the restore" || no "T11 remote: missing restore report"
[ "$LOCAL_AFTER" = "$LOCAL_ORIG" ] && ok "T11 local: wrapper byte-identical to pre-edit content (genuinely restored)" \
	|| no "T11 local: wrapper NOT restored — left mangled after a failed gate"
[ "$REMOTE_AFTER" = "$REMOTE_ORIG" ] && ok "T11 remote: wrapper byte-identical to pre-edit content (genuinely restored)" \
	|| no "T11 remote: wrapper NOT restored — left mangled after a failed gate"
echo "$LOCAL_OUT" | grep -q 'OK: .sig allowlist entries removed' \
	&& no "T11 local: falsely reported success despite the syntax failure" \
	|| ok "T11 local: does not report false success"
echo "$REMOTE_OUT" | grep -q 'OK: .sig allowlist removal complete' \
	&& no "T11 remote: falsely reported success despite the syntax failure" \
	|| ok "T11 remote: does not report false success"

# =============================================================================
# T12: entry guard -- WEB_ADMIN_KEY unreadable => exit 2 BEFORE any ssh/scp.
# Safety: the run is hermetic (env -i, HOME in the temp dir, reserved host
# name host.invalid) and PATH starts with recording stubs for every network
# tool; if the guard is ever broken the script reaches a stub, never a host.
# rc alone is not enough (exit 2 is not unique to this branch), so the
# branch's own stderr sentence and a zero stub-call count are checked too.
# =============================================================================
echo "[T12] unreadable WEB_ADMIN_KEY => exit 2, key-not-readable message, no ssh/scp call"
G_HOME="${WORK}/guard-home"; G_BIN="${WORK}/guard-bin"; G_LOG="${WORK}/guard-calls.log"
mkdir -p "$G_HOME" "$G_BIN"; : > "$G_LOG"
for tool in ssh scp sftp rsync curl; do
	printf '#!/bin/sh\necho "%s $*" >> "%s"\nexit 97\n' "$tool" "$G_LOG" > "$G_BIN/$tool"
	chmod +x "$G_BIN/$tool"
done
G_ERR="$(env -i PATH="$G_BIN:/usr/bin:/bin" HOME="$G_HOME" SKIP_SSH=0 \
	WEB_ADMIN_HOST=host.invalid WEB_ADMIN_KEY="$G_HOME/no-such-key" \
	"$BASH" "$INSTALLER" 2>&1 >/dev/null)"; G_RC=$?
[ "$G_RC" = 2 ] && ok "T12 exits 2 when the key is unreadable" || no "T12 expected exit 2, got $G_RC"
echo "$G_ERR" | grep -q 'SSH key not readable' && ok "T12 prints the key-not-readable message" || no "T12 key-not-readable message missing"
G_CALLS="$(wc -l < "$G_LOG" | tr -d ' ')"
[ "$G_CALLS" = 0 ] && ok "T12 made no ssh/scp/network call" || no "T12 stub network tool was called $G_CALLS time(s): $(head -1 "$G_LOG")"

echo
echo "----------------------------------------"
t_summary install-web-host-sig-allowlist || true
[ "$FAIL" -eq 0 ] && { echo "RESULT: PASS"; exit 0; }
echo "RESULT: FAIL"
exit 1
