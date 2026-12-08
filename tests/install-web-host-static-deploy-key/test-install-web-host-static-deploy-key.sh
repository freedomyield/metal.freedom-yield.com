#!/usr/bin/env bash
# Scenario tests for scripts/install-web-host-static-deploy-key.sh (local mode).
# Exercises the SKIP_SSH=1 local-file path so no real host is contacted.
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "${DIR}/../.." && pwd)"
. "${REPO}/tests/lib/tmpdir-guard.sh"
INSTALLER="${REPO}/scripts/install-web-host-static-deploy-key.sh"
. "${REPO}/tests/lib/assert.sh"
ok(){ t_pass "$1"; }
no(){ t_fail "$1"; }

WORK=""; cleanup(){ [ -n "${WORK}" ] && tg_remove_tmpdir "$WORK"; }; trap cleanup EXIT

setup(){
  WORK="$(tg_make_tmpdir work)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
  AK="${WORK}/authorized_keys"
  # a pre-existing UNRELATED entry (co-tenant project) that must survive
  printf 'command="rrsync -ro /home/other/project",no-pty ssh-ed25519 AAAAOTHER other@x\n' > "${AK}"
  PUB="${WORK}/ci.pub"
  printf 'ssh-ed25519 AAAACIKEYDATA freedom-yield-static-deploy\n' > "${PUB}"
}
run(){ SKIP_SSH=1 AUTHORIZED_KEYS_FILE="${AK}" CI_PUBKEY="${PUB}" \
       WEB_ROOT="/home/acct/metal.freedom-yield.com/public" \
       WEB_ADMIN_HOST="unused-in-local" bash "${INSTALLER}" "$@" 2>&1; }

echo "================================================================"
echo "install-web-host-static-deploy-key.sh — scenario tests"
echo "================================================================"

echo "[T1] installs a restricted line for the CI key"
setup; OUT="$(run)"; RC=$?
# restrictions are checked on the CI key's own line only (the fixture's co-tenant line also has no-pty)
CILINE="$(grep 'freedom-yield-static-deploy' "${AK}" | grep 'rrsync -wo' || true)"
if [ "${RC}" = 0 ] \
   && grep -q 'command="rrsync -wo /home/acct/metal.freedom-yield.com/public"' "${AK}" \
   && [ -n "${CILINE}" ] \
   && printf '%s' "${CILINE}" | grep -q 'no-pty' \
   && printf '%s' "${CILINE}" | grep -q 'no-agent-forwarding' \
   && printf '%s' "${CILINE}" | grep -q 'no-port-forwarding' \
   && printf '%s' "${CILINE}" | grep -q 'no-X11-forwarding'; then ok "T1 restricted line installed"; else no "T1 (rc=${RC})"; fi

echo "[T2] the unrelated co-tenant entry is untouched"
grep -q 'AAAAOTHER other@x' "${AK}" && ok "T2 other entry preserved" || no "T2 other entry lost"

echo "[T3] a backup was written"
ls "${AK}".bak-* >/dev/null 2>&1 && ok "T3 backup present" || no "T3 no backup"

echo "[T4] idempotent — second run makes no change and exits 0"
cp "${AK}" "${WORK}/ak.before"; OUT="$(run)"; RC=$?
if [ "${RC}" = 0 ] && cmp -s "${AK}" "${WORK}/ak.before"; then ok "T4 idempotent"; else no "T4 (rc=${RC})"; fi

echo "[T5] fails closed when CI_PUBKEY missing"
setup; if CI_PUBKEY="${WORK}/nope.pub" SKIP_SSH=1 AUTHORIZED_KEYS_FILE="${AK}" \
        WEB_ROOT="/home/acct/x/public" WEB_ADMIN_HOST=u bash "${INSTALLER}" >/dev/null 2>&1; then
  no "T5 should fail"; else ok "T5 fails closed on missing pubkey"; fi

echo ""
t_summary install-web-host-static-deploy-key
