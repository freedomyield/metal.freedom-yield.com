#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# tests/install-notify-route/mutants-touched-scripts.sh — mutation net for the scripts and tests that Task 4a edited
# besides the installer (tier 2): the cron allowlist, the cron generators, the bootstrap, the backup list, the token tool, the b6 baselines.
# What: copies scripts/ tests/ docs/ config/ bin/ to a temp tree, puts the OLD behaviour (or a broken guard) back into ONE
#   file of the copy per mutant, runs that file's own test in the copy; every mutant must make it FAIL (killed).
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/install-notify-route/mutants-touched-scripts.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; the real scripts are never written.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
WORK="$(tg_make_tmpdir touched-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

MUTANT_INDEX=0
SURVIVED=0
NOOP=0
KILLED=0

make_tree() { # <dir>
  mkdir -p "$1"
  cp -R "$REPO_ROOT/scripts" "$REPO_ROOT/tests" "$REPO_ROOT/docs" "$REPO_ROOT/config" "$REPO_ROOT/bin" "$1/"
  # copy-only edit of the old tests: macOS mktemp -t ignores TMPDIR and some tests write under /tmp, both of which a sandbox
  # forbids; send them to the disposable TMPDIR (the real test files are not touched)
  perl -pi -e 's#mktemp -d -t ([A-Za-z0-9._-]+)#mktemp -d "\$TMPDIR/$1"#; s#\$\(mktemp -d\)#\$(mktemp -d "\$TMPDIR/d.XXXXXX")#g; s#/tmp/#$ENV{TMPDIR}/#g' \
    "$1/tests/check-cron-file/test-check-cron-file.sh" \
    "$1/tests/watch-validators/test-install-watch-cron.sh" "$1/tests/anchor-watch/test-install-anchor-watch-alert-only.sh" \
    "$1/tests/backup-host-config/test-backup-host-config.sh"
  # the same for the two cron generators that call a bare mktemp (copies only)
  perl -pi -e 's#\$\(mktemp\)#\$(mktemp "\$TMPDIR/m.XXXXXX")#g' "$1/scripts/install-watch-cron.sh" "$1/scripts/install-anchor-watch-alert-only.sh"
}

# run_test <tree> <test file under the tree> — bash tests and python tests.
run_test() {
  case "$2" in
    *.py) (cd "$1" && python3 -m unittest "$2") ;;
    *backup-host-config*) BACKUP_TEST_ONLY=happy bash "$1/$2" ;; # the case that names the known entries (one other case fails in a sandbox)
    *) bash "$1/$2" ;;
  esac
}

# mutant <name> <test file> <file> <old text> <new text> [<file2> <old2> <new2>] — replaces the first literal <old text>.
mutant() {
  local name="$1" test_file="$2" dir changed=0 triple_file triple_old triple_new
  shift 2
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  dir="$WORK/m$MUTANT_INDEX"
  make_tree "$dir"
  while [ "$#" -ge 3 ]; do
    triple_file="$1"; triple_old="$2"; triple_new="$3"; shift 3
    cp "$dir/$triple_file" "$dir/$triple_file.orig"
    MUT_OLD="$triple_old" MUT_NEW="$triple_new" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$dir/$triple_file"
    if ! cmp -s "$dir/$triple_file.orig" "$dir/$triple_file"; then changed=1; fi
    rm -f "$dir/$triple_file.orig"
  done
  if [ "$changed" -eq 0 ]; then
    echo "FAIL - mutant [$name]: the replacement did not change the copy (net would be empty)"
    NOOP=$((NOOP + 1))
    return
  fi
  if run_test "$dir" "$test_file" > "$WORK/log-$MUTANT_INDEX" 2>&1; then
    echo "FAIL - mutant [$name] SURVIVED ($test_file passed)"
    SURVIVED=$((SURVIVED + 1))
  else
    echo "ok   - mutant [$name] killed by $test_file: $(grep -E '^(FAIL|ERROR|RuntimeError)' "$WORK/log-$MUTANT_INDEX" | head -n 1 | cut -c1-100)"
    KILLED=$((KILLED + 1))
  fi
}

# the unmutated copy must pass every test first, otherwise "killed" means nothing
make_tree "$WORK/base"
for t in tests/check-cron-file/test-check-cron-file.sh \
  tests/watch-validators/test-install-watch-cron.sh tests/anchor-watch/test-install-anchor-watch-alert-only.sh \
  tests/vps-bootstrap/test-vps-bootstrap-notify-guidance.sh tests/backup-host-config/test-backup-host-config.sh \
  tests/install-notify-route/test-make-notify-relay-token.sh tests/ops/test_b6_enable_cron.py; do
  if ! run_test "$WORK/base" "$t" > "$WORK/log-base" 2>&1; then
    echo "FAIL - baseline: $t fails on the unmutated copy"
    grep -E 'FAIL|rror' "$WORK/log-base" | head -n 5; tail -n 3 "$WORK/log-base"
    exit 1
  fi
done
echo "ok   - baseline passes (7 tests)"

# ---- the cron allowlist (both lists) keeps notify-flush.sh and drops the deleted notify.sh
mutant "k1 the allowlist of check-cron-file.sh names the deleted notify.sh again" tests/check-cron-file/test-check-cron-file.sh \
  scripts/check-cron-file.sh 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify-flush.sh ' 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify.sh '
mutant "k2 both allowlists (kept in lock-step) name notify.sh instead of notify-flush.sh" tests/check-cron-file/test-check-cron-file.sh \
  scripts/check-cron-file.sh 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify-flush.sh ' 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify.sh ' \
  scripts/install-cron-env-headers.sh 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify-flush.sh ' 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify.sh '
mutant "k3 notify-flush.sh is dropped from both allowlists (lock-step kept)" tests/check-cron-file/test-check-cron-file.sh \
  scripts/check-cron-file.sh 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify-flush.sh ' 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="' \
  scripts/install-cron-env-headers.sh 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="notify-flush.sh ' 'KNOWN_SIDE_EFFECT_CRON_BASENAMES="'

# ---- the cron generators carry no old notify env line
mutant "w1 install-watch-cron.sh writes the old topic env line again" tests/watch-validators/test-install-watch-cron.sh \
  scripts/install-watch-cron.sh 'FY_LIVE=1
0 0,4,8,12' 'FY_LIVE=1
NTFY_TOPIC_FILE=/etc/freedom-yield/ntfy-topic
0 0,4,8,12'
mutant "w2 install-watch-cron.sh loses FY_LIVE=1" tests/watch-validators/test-install-watch-cron.sh \
  scripts/install-watch-cron.sh 'FY_LIVE=1
0 0,4,8,12' '0 0,4,8,12'
mutant "a1 the alert-only installer stops checking for the notify lib" tests/anchor-watch/test-install-anchor-watch-alert-only.sh \
  scripts/install-anchor-watch-alert-only.sh '[ -f "$NOTIFY_SEND_LIB" ] ||' ':; #'
mutant "a2 the alert-only installer checks the deleted notify.sh again" tests/anchor-watch/test-install-anchor-watch-alert-only.sh \
  scripts/install-anchor-watch-alert-only.sh 'NOTIFY_SEND_LIB="${REPO}/scripts/lib/notify-send.sh"' 'NOTIFY_SEND_LIB="${REPO}/scripts/notify.sh"'

# ---- the bootstrap makes no topic
mutant "v1 the bootstrap generates a topic again" tests/vps-bootstrap/test-vps-bootstrap-notify-guidance.sh \
  scripts/vps-bootstrap.sh '  echo "Notices need the token' '  openssl rand -hex 16 > /dev/null
  echo "Notices need the token'
mutant "v2 the bootstrap names a mode the installer does not have" tests/vps-bootstrap/test-vps-bootstrap-notify-guidance.sh \
  scripts/vps-bootstrap.sh 'install-notify-route.sh --install-spool' 'install-notify-route.sh --install-queue'

# ---- the backup list
mutant "b1 the backup list names the old topic file again" tests/backup-host-config/test-backup-host-config.sh \
  scripts/operator-local/backup-host-config.sh 'KNOWN_NAMES=(web-host calendar-token' 'KNOWN_NAMES=(web-host ntfy-topic calendar-token'

# ---- the token tool reads the token form from the config
mutant "t1 the token tool writes the token form into itself" tests/install-notify-route/test-make-notify-relay-token.sh \
  scripts/operator-local/make-notify-relay-token.sh '[[ "$token" =~ $FYD_NOTIFY_TOKEN_PATTERN ]]' '[[ "$token" =~ ^[A-Za-z0-9_-]{43}$ ]]'
mutant "t2 the token tool reads notify-text.sh again" tests/install-notify-route/test-make-notify-relay-token.sh \
  scripts/operator-local/make-notify-relay-token.sh "RELAY_TOKEN_CONFIG_LIB_REL='../lib/notify-config.sh'" "RELAY_TOKEN_CONFIG_LIB_REL='../lib/notify-text.sh'"

# ---- the b6 baselines carry no topic line
mutant "p1 the b6 constant of the old topic line comes back" tests/ops/test_b6_enable_cron.py \
  scripts/ops/b6-enable-metal-anomalies-cron.py "ENV_LINE = 'ANOMALY_STATE_DIR=/var/lib/freedom-yield\n'" "ENV_LINE = 'ANOMALY_STATE_DIR=/var/lib/freedom-yield\n'
NTFY_ENV_LINE = 'NTFY_TOPIC_FILE=/etc/freedom-yield/ntfy-topic\n'"
mutant "p2 the topic line is back in the ACTIVE baseline" tests/ops/test_b6_enable_cron.py \
  scripts/ops/b6-enable-metal-anomalies-cron.py "ACTIVE = (
    b'# === MAINTENANCE PAUSE ===\n'" "ACTIVE = (
    b'NTFY_TOPIC_FILE=/etc/freedom-yield/ntfy-topic\n'
    b'# === MAINTENANCE PAUSE ===\n'"

echo "---"
echo "mutants: killed=$KILLED survived=$SURVIVED no-op=$NOOP of $MUTANT_INDEX"
[ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ]
