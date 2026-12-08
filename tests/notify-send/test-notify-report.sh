#!/usr/bin/env bash
# tests/notify-send/test-notify-report.sh — contract of scripts/notify-report.sh (spec 5.4): every item shows, and it writes and sends nothing.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads a temp spool; a fake journalctl and a fake curl; nothing leaves the machine.
# NOTIFY_SCRIPTS_UNDER_TEST=<dir> tries another copy of scripts/ (the mutation net uses it).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS_UNDER_TEST="${NOTIFY_SCRIPTS_UNDER_TEST:-$REPO_ROOT/scripts}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"

. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
TMP_ROOT="$(tg_make_tmpdir notify-report-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup_all() { notify_fake_cleanup; chmod -R u+rwx "$TMP_ROOT" 2>/dev/null; tg_remove_tmpdir "$TMP_ROOT"; }
trap cleanup_all EXIT
notify_fake_setup "$TMP_ROOT"
ROOT="$TMP_ROOT/root"
mkdir -p "$ROOT/scripts/lib"
for lib in notify-config notify-text notify-put notify-spool; do cp "$SCRIPTS_UNDER_TEST/lib/$lib.sh" "$ROOT/scripts/lib/$lib.sh"; done
cp "$SCRIPTS_UNDER_TEST/notify-report.sh" "$ROOT/scripts/notify-report.sh"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/notify-spool.sh"
REPORT="$ROOT/scripts/notify-report.sh"
DIR="$FYD_NOTIFY_SPOOL_DIR"
OUT="$NOTIFY_FAKE_REC/report.out"
ERR="$NOTIFY_FAKE_REC/report.err"
RC=0
NL=$'\n'

# a fake journalctl: records its argv, prints the lines of $TMP_ROOT/journal.txt
JBIN="$TMP_ROOT/jbin"; mkdir -p "$JBIN"
cat > "$JBIN/journalctl" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "$NOTIFY_FAKE_REC/journalctl.argv"
cat "$NOTIFY_FAKE_JOURNAL"
exit "${NOTIFY_FAKE_JOURNAL_RC:-0}"
FAKE
chmod +x "$JBIN/journalctl"
NOTIFY_FAKE_JOURNAL="$TMP_ROOT/journal.txt"; export NOTIFY_FAKE_JOURNAL
PATH="$JBIN:$NOTIFY_FAKE_PATH"
# a PATH with what the report needs and no journalctl
NOJ_BIN="$TMP_ROOT/nojournal-bin"; mkdir -p "$NOJ_BIN"
for tool in bash cat find wc dirname env tr stat date head tail sed mv rm mkdir ls sort cut mktemp jq chmod rmdir awk uniq sha256sum shasum perl; do
  tool_path="$(command -v "$tool")" && ln -s "$tool_path" "$NOJ_BIN/$tool"
done

iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
item_path() { local key; key="$(notify_spool_key default "$1" "b-$1")"; printf '%s' "$DIR"/*-"${key:0:16}".json; }
backdate() {
  local path="$1" epoch iso key
  epoch=$(($(date +%s) - $2)); iso="$(iso_of "$epoch")"; key="${path##*-}"
  jq --arg t "$iso" '.queued_at_utc = $t | .last_at_utc = $t' "$path" > "$path.new" && mv "$path.new" "$DIR/$epoch-$key" && { [ "$path" = "$DIR/$epoch-$key" ] || rm -f "$path"; }
}
queue() { notify_spool_store default "$1" "b-$1" "$3" && backdate "$(item_path "$1")" "$2"; }
spool_sha() { (cd "$DIR" && find . | LC_ALL=C sort | while read -r f; do if [ -f "$f" ]; then shasum -a 256 "$f"; else echo "$f"; fi; done | shasum -a 256 | cut -d' ' -f1); }
report() { bash "$REPORT" "$@" > "$OUT" 2> "$ERR"; RC=$?; }
line_of() { grep -F -- "$1" "$OUT" | head -n 1; }

chmod -R u+rwx "$DIR" 2>/dev/null; rm -rf "${DIR:?}"; mkdir -p "$DIR"; chmod 700 "$DIR"
queue R1 7200 http_503; queue R2 3600 http_503; queue R3 60 curl_28
printf '4\n' > "$DIR/dropped_count"
mkdir -p "$DIR/rejected" "$DIR/corrupt"; : > "$DIR/rejected/1700000000-aaaaaaaaaaaaaaaa.json"; : > "$DIR/corrupt/1700000001-bbbbbbbbbbbbbbbb.json"; : > "$DIR/corrupt/1700000002-cccccccccccccccc.json"
oldest_epoch="$(notify_spool_oldest_epoch)"
cat > "$NOTIFY_FAKE_JOURNAL" <<'J'
metal-notify: put 204
metal-notify: put 204
metal-notify: put priority_defaulted
metal-notify: spooled http_503
metal-notify: spooled http_503
metal-notify: spooled curl_28
metal-notify: flushed 204
metal-notify: dropped expired Some title
metal-notify: lost spool_full
some other tag line
J
before="$(spool_sha)"; notify_fake_reset_rec
report
t_assert_eq "report: exit 0" 0 "$RC"
t_assert_eq "report: waiting items" "溜めの件数: 3" "$(line_of '溜めの件数:')"
t_assert_eq "report: the oldest time in JST" "最も古い時刻: $(notify_text_format_jst "$oldest_epoch") JST" "$(line_of '最も古い時刻:')"
t_assert_eq "report: last_failure counts per word, most first" "  2 http_503${NL}  1 curl_28" "$(grep -A2 'last_failure の語ごとの数' "$OUT" | sed -n '2,3p')"
t_assert_eq "report: dropped_count" "捨てた数 (dropped_count): 4" "$(line_of 'dropped_count')"
t_assert_eq "report: rejected/ count" "rejected/: 1" "$(line_of 'rejected/:')"
t_assert_eq "report: corrupt/ count" "corrupt/: 2" "$(line_of 'corrupt/:')"
t_assert_eq "report: journal put 204" "  put 204: 2" "$(line_of 'put 204:')"
t_assert_eq "report: journal spooled per word" "  spooled http_503: 2" "$(line_of 'spooled http_503')"
t_assert_eq "report: journal spooled per word (curl_28)" "  spooled curl_28: 1" "$(line_of 'spooled curl_28')"
t_assert_eq "report: journal flushed" "  flushed 204: 1" "$(line_of 'flushed 204')"
t_assert_eq "report: journal dropped (the title is shown by word only)" "  dropped expired: 1" "$(line_of 'dropped expired')"
t_assert_eq "report: journal lost" "  lost spool_full: 1" "$(line_of 'lost spool_full')"
t_assert_eq "report: journal totals per action" "  動き合計 spooled: 3" "$(line_of '動き合計 spooled')"
t_assert_eq "report: lines of another tag are not counted" 0 "$(grep -c 'some' "$OUT")"
t_assert_eq "report: journalctl was asked for the tag, since today" "-t metal-notify --since today -o cat -q --no-pager" "$(cat "$NOTIFY_FAKE_REC/journalctl.argv")"

# it writes and sends nothing
t_assert_eq "report: the spool is byte for byte the same (files, names, dirs)" "$before" "$(spool_sha)"
t_assert_eq "report: 0 puts" 0 "$(notify_fake_put_count)"
t_assert_eq "report: nothing on stderr" "" "$(cat "$ERR")"
t_assert_eq "report: the lock was not made" 0 "$([ -e "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"
t_assert_eq "report: no logger line" 0 "$([ -f "$NOTIFY_FAKE_REC/logger.log" ] && wc -l < "$NOTIFY_FAKE_REC/logger.log" | tr -d ' ' || echo 0)"
# even with expired and broken items it only reads
printf 'not json' > "$DIR/$(($(date +%s) - 99999999))-dddddddddddddddd.json"
before="$(spool_sha)"; report
t_assert_eq "report: an expired, unreadable item is not touched" "$before" "$(spool_sha)"
t_assert_eq "report: an unreadable item shows as unreadable" 1 "$(grep -c 'unreadable' "$OUT")"

# --since is passed through
notify_fake_reset_rec; report --since yesterday
t_assert_eq "report --since: passed to journalctl" "-t metal-notify --since yesterday -o cat -q --no-pager" "$(cat "$NOTIFY_FAKE_REC/journalctl.argv")"
t_assert_eq "report --since: shown" 1 "$(grep -c '^journal (yesterday):' "$OUT")"
for args in "x" "--since" "--since a b" "--now yesterday"; do
  # shellcheck disable=SC2086
  report $args; t_assert_eq "report args [$args]: exit 64" 64 "$RC"
done

# no journalctl
PATH="$NOJ_BIN:$NOTIFY_FAKE_STATBIN"; report; PATH="$JBIN:$NOTIFY_FAKE_PATH"
t_assert_eq "report: no journalctl -> 'journal: 無し', exit 0" "0 journal: 無し" "$RC $(line_of 'journal:')"
t_assert_eq "report: the spool part is still shown without journalctl" "溜めの件数: 4" "$(line_of '溜めの件数:')"
# journalctl fails
NOTIFY_FAKE_JOURNAL_RC=1 report
t_assert_eq "report: journalctl failing is said, not hidden" 1 "$(grep -c '^journal: 読めない' "$OUT")"

# an empty spool and an empty journal
rm -rf "${DIR:?}"; mkdir -p "$DIR"; chmod 700 "$DIR"; : > "$NOTIFY_FAKE_JOURNAL"
report
t_assert_eq "report (empty): exit 0" 0 "$RC"
t_assert_eq "report (empty): 0 waiting" "溜めの件数: 0" "$(line_of '溜めの件数:')"
t_assert_eq "report (empty): no oldest time" "最も古い時刻: 無し" "$(line_of '最も古い時刻:')"
t_assert_eq "report (empty): no journal lines said so" 1 "$(grep -c '(行なし)' "$OUT")"
# the spool dir is not usable: said, exit 1, the journal is still shown
rm -rf "${DIR:?}"
report
t_assert_eq "report (no spool dir): exit 1" 1 "$RC"
t_assert_eq "report (no spool dir): said" 1 "$(grep -c '^溜めの dir: 使えない' "$OUT")"
t_assert_eq "report (no spool dir): the journal part is still shown" 1 "$(grep -c '^journal (today):' "$OUT")"
t_assert_eq "report (no spool dir): nothing was created" 0 "$([ -e "$DIR" ] && echo 1 || echo 0)"

t_summary "notify-report"
