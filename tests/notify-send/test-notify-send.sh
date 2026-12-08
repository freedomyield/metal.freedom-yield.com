#!/usr/bin/env bash
# tests/notify-send/test-notify-send.sh — contract of fyd_notify (scripts/lib/side-effects.sh) and notify_send (scripts/lib/notify-send.sh)
# (spec 5.2, 5.3, 6.7, 7; properties 2, 3, 5, 6, 7, 13, and the argument rule of 15).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. A fake curl/logger/stat and a temp spool; nothing leaves the machine.
# NOTIFY_SCRIPTS_UNDER_TEST=<dir> tries another copy of scripts/ (the mutation net uses it).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS_UNDER_TEST="${NOTIFY_SCRIPTS_UNDER_TEST:-$REPO_ROOT/scripts}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"

. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
TMP_ROOT="$(tg_make_tmpdir notify-send-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup_all() { notify_fake_cleanup; chmod -R u+rwx "$TMP_ROOT" 2>/dev/null; tg_remove_tmpdir "$TMP_ROOT"; }
trap cleanup_all EXIT
notify_fake_setup "$TMP_ROOT"
# the tree the code under test lives in: <root>/scripts/... and <root>/public/api/validator.json (the [Uptime] footer)
ROOT="$TMP_ROOT/root"
mkdir -p "$ROOT/scripts/lib" "$ROOT/public/api"
for lib in side-effects notify-config notify-text notify-put notify-spool notify-send; do cp "$SCRIPTS_UNDER_TEST/lib/$lib.sh" "$ROOT/scripts/lib/$lib.sh"; done
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/side-effects.sh"
PATH="$NOTIFY_FAKE_PATH"
NL=$'\n'
DIR="$FYD_NOTIFY_SPOOL_DIR"
CONF_TOKEN="$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_TOKEN_FILE_NAME"
CONF_URL="$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_URL_FILE_NAME"
ERR="$NOTIFY_FAKE_REC/stderr.txt"
LOGGER="$NOTIFY_FAKE_REC/logger.log"
RC=0

fresh() {
  chmod -R u+rwx "$DIR" 2>/dev/null; rm -rf "${DIR:?}"; mkdir -p "$DIR"; chmod 700 "$DIR"
  notify_fake_reset_rec
  chmod u+rwx "$FYD_NOTIFY_CONF_DIR" 2>/dev/null; mkdir -p "$FYD_NOTIFY_CONF_DIR"; notify_fake_write_conf
  NOTIFY_FAKE_CODE=204; NOTIFY_FAKE_CURL_RC=0
  FY_LIVE=1; FYD_NOTIFY_SENT_COUNT=0; FYD_NOTIFY_LOST_COUNT=0
  rm -f "${ROOT:?}/public/api/validator.json"
}
# notify <args...> — one fyd_notify in this shell (so the two counters stay visible); sets RC, stderr goes to $ERR
notify() { fyd_notify "$@" 2> "$ERR"; RC=$?; }
first_item() { notify_spool_list | head -n 1; }
iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
item_path() { local key; key="$(notify_spool_key default "$1" "$2")"; printf '%s' "$DIR"/*-"${key:0:16}".json; }
# backdate <item path> <seconds ago> — the item as if it had been placed that long ago (name and times), so the order is certain
backdate() {
  local path="$1" epoch iso key
  epoch=$(($(date +%s) - $2)); iso="$(iso_of "$epoch")"; key="${path##*-}"
  jq --arg t "$iso" '.queued_at_utc = $t | .last_at_utc = $t' "$path" > "$path.new" && mv "$path.new" "$DIR/$epoch-$key" && { [ "$path" = "$DIR/$epoch-$key" ] || rm -f "$path"; }
}
# queue <title> <body> <seconds ago> <word> — a waiting item, put in directly
queue() { notify_spool_store default "$1" "$2" "$4" && backdate "$(item_path "$1" "$2")" "$3"; }
count_of() { if [ -f "$2" ]; then grep -c -F -- "$1" "$2"; else echo 0; fi; }
puts() { notify_fake_put_count; }
spooled() { notify_fake_spool_count; }
uptime_is() { printf '{"uptime":{"network":%s}}\n' "$1" > "$ROOT/public/api/validator.json"; }
# a PATH that has what the route needs but no curl (the fake logger and stat come along)
NOCURL_BIN="$TMP_ROOT/nocurl-bin"; mkdir -p "$NOCURL_BIN"
for tool in bash cat find wc dirname env tr date head tail sed mv rm mkdir ls sort cut mktemp jq chmod rmdir awk uniq sha256sum shasum perl; do
  tool_path="$(command -v "$tool")" && ln -s "$tool_path" "$NOCURL_BIN/$tool"
done
ln -s "$NOTIFY_FAKE_BIN/logger" "$NOCURL_BIN/logger"; ln -s "$NOTIFY_FAKE_STATBIN/stat" "$NOCURL_BIN/stat"

# ====================================================================== 204
fresh; notify default "T204" "hello"
t_assert_eq "204: rc 0" 0 "$RC"
t_assert_eq "204: one put" 1 "$(puts)"
t_assert_eq "204: nothing waits" 0 "$(spooled)"
t_assert_eq "204: project" Metal "$(notify_fake_put_field 1 project)"
t_assert_eq "204: title has the priority word" "【通常】T204" "$(notify_fake_put_field 1 title)"
t_assert_eq "204: body" "hello" "$(notify_fake_put_field 1 body)"
t_assert_eq "204: the log line" 1 "$(count_of 'metal-notify: put 204' "$LOGGER")"
t_assert_eq "204: the same line on stderr" 1 "$(count_of 'metal-notify: put 204' "$ERR")"
t_assert_eq "204: SENT_COUNT 1" 1 "$FYD_NOTIFY_SENT_COUNT"
t_assert_eq "204: LOST_COUNT 0" 0 "$FYD_NOTIFY_LOST_COUNT"
for prio in urgent high low min; do
  fresh; notify "$prio" "T" "b"
  want="$(printf '%s' "$FYD_NOTIFY_PRIORITY_WORDS" | tr ' ' '\n' | sed -n "s/^$prio=//p")"
  t_assert_eq "priority: $prio -> 【${want}】" "【${want}】T" "$(notify_fake_put_field 1 title)"
done
fresh; uptime_is 99.5; notify default T body
t_assert_eq "footer: [Uptime] from the validator json" "body${NL}${NL}[Uptime] 99.5%" "$(notify_fake_put_field 1 body)"

# ====================================================================== every failure type of spec 7 is kept (property 2)
# code|curl rc|expected word|maybe_delivered
for row in "400|0|http_400|false" "401|0|http_401|false" "404|0|http_404|false" "405|0|http_405|false" "413|0|http_413|false" \
           "500|0|http_500|true" "503|0|http_503|false" "507|0|http_507|false" "502|0|http_502|true" "200|0|http_200|true" \
           "204|6|curl_6|false" "204|28|curl_28|true" "204|52|curl_52|true" "204|7|curl_7|false" "204|56|curl_56|true"; do
  IFS='|' read -r code curl_rc word maybe <<< "$row"
  fresh; NOTIFY_FAKE_CODE="$code"; NOTIFY_FAKE_CURL_RC="$curl_rc"
  notify high "KEEP-$word" "body of $word"
  t_assert_eq "keep $word: rc 0" 0 "$RC"
  t_assert_eq "keep $word: one put" 1 "$(puts)"
  t_assert_eq "keep $word: one item waits" 1 "$(spooled)"
  t_assert_eq "keep $word: last_failure" "$word" "$(jq -r .last_failure "$(first_item)")"
  t_assert_eq "keep $word: maybe_delivered" "$maybe" "$(jq -r .maybe_delivered "$(first_item)")"
  t_assert_eq "keep $word: the original title and body are kept (no priority word, no footer)" "KEEP-$word|body of $word|high" "$(jq -r '"\(.title)|\(.body)|\(.priority)"' "$(first_item)")"
  t_assert_eq "keep $word: log line 'spooled $word'" 1 "$(count_of "metal-notify: spooled $word" "$LOGGER")"
  t_assert_eq "keep $word: SENT_COUNT 1 (kept counts as sent)" 1 "$FYD_NOTIFY_SENT_COUNT"
  t_assert_eq "keep $word: LOST_COUNT 0" 0 "$FYD_NOTIFY_LOST_COUNT"
done
# the words decided before the put: the put is not even tried
fresh; rm -f "${CONF_TOKEN:?}"; notify default T b
t_assert_eq "keep no_token: rc 0, 0 puts, 1 item" "0 0 1 no_token" "$RC $(puts) $(spooled) $(jq -r .last_failure "$(first_item)")"
fresh; rm -f "${CONF_URL:?}"; notify default T b
t_assert_eq "keep no_url: rc 0, 0 puts, 1 item" "0 0 1 no_url" "$RC $(puts) $(spooled) $(jq -r .last_failure "$(first_item)")"
fresh; printf 'short\n' > "$CONF_TOKEN"; chmod 640 "$CONF_TOKEN"; notify default T b
t_assert_eq "keep bad_token: rc 0, 0 puts, 1 item" "0 0 1 bad_token" "$RC $(puts) $(spooled) $(jq -r .last_failure "$(first_item)")"
fresh; chmod 644 "$CONF_TOKEN"; notify default T b
t_assert_eq "keep bad_conf_perms: rc 0, 0 puts, 1 item" "0 0 1 bad_conf_perms" "$RC $(puts) $(spooled) $(jq -r .last_failure "$(first_item)")"
fresh; printf '%s\n' 'http://insecure.example.invalid/notify-relay/put' > "$CONF_URL"; chmod 640 "$CONF_URL"; notify default T b
t_assert_eq "keep bad_url: rc 0, 0 puts, 1 item" "0 0 1 bad_url" "$RC $(puts) $(spooled) $(jq -r .last_failure "$(first_item)")"
fresh; rm -rf "${FYD_NOTIFY_CONF_DIR:?}"; notify default T b
t_assert_eq "keep (no conf dir -> no_token): rc 0, 0 puts, 1 item" "0 0 1 no_token" "$RC $(puts) $(spooled) $(jq -r .last_failure "$(first_item)")"
fresh; PATH="$NOCURL_BIN" notify default T b; PATH="$NOTIFY_FAKE_PATH"
t_assert_eq "keep no_curl: rc 0, 1 item" "0 1 no_curl" "$RC $(spooled) $(jq -r .last_failure "$(first_item)")"

# ====================================================================== lost: it cannot even be kept (property 3)
fresh; PATH="$NOTIFY_FAKE_PATH_NOJQ" notify default T b; PATH="$NOTIFY_FAKE_PATH"
t_assert_eq "lost: no jq -> rc 2" 2 "$RC"
t_assert_eq "lost: no jq -> LOST_COUNT 1, SENT_COUNT 0" "1 0" "$FYD_NOTIFY_LOST_COUNT $FYD_NOTIFY_SENT_COUNT"
t_assert_eq "lost: no jq -> log 'lost no_spool_dir'" 1 "$(count_of 'metal-notify: lost no_spool_dir' "$ERR")"
fresh; rm -rf "${DIR:?}"; NOTIFY_FAKE_CODE=503; notify default T b
t_assert_eq "lost: no spool dir, 503 -> rc 2" 2 "$RC"
t_assert_eq "lost: the log line on stderr" 1 "$(count_of 'metal-notify: lost no_spool_dir' "$ERR")"
t_assert_eq "lost: the same line to logger" 1 "$(count_of 'metal-notify: lost no_spool_dir' "$LOGGER")"
t_assert_eq "lost: LOST_COUNT 1, SENT_COUNT 0" "1 0" "$FYD_NOTIFY_LOST_COUNT $FYD_NOTIFY_SENT_COUNT"
fresh; rm -rf "${DIR:?}"; NOTIFY_FAKE_CODE=204; notify default T b
t_assert_eq "no spool dir but a 204: rc 0 (nothing needs keeping)" 0 "$RC"
fresh; rm -rf "${DIR:?}"; mkdir "$TMP_ROOT/real"; ln -s "$TMP_ROOT/real" "$DIR"; NOTIFY_FAKE_CODE=503; notify default T b
t_assert_eq "lost: the spool dir is a link -> rc 2" 2 "$RC"
t_assert_eq "lost: nothing written through the link" "" "$(ls -A "$TMP_ROOT/real")"
rm -f "${DIR:?}"; rm -rf "${TMP_ROOT:?}/real"
fresh; rm -rf "${DIR:?}"; : > "$DIR"; NOTIFY_FAKE_CODE=503; notify default T b
t_assert_eq "lost: the spool 'dir' is a file -> rc 2" 2 "$RC"
rm -f "${DIR:?}"
fresh; chmod 500 "$DIR"
if [ "$(id -u)" != 0 ]; then
  NOTIFY_FAKE_CODE=503; notify default T b
  t_assert_eq "lost: a spool dir that cannot be written -> rc 2" 2 "$RC"
fi
chmod 700 "$DIR"
# full: 500 waiting
fresh; NOTIFY_FAKE_CODE=503
notify default FIRST b; template="$(first_item)"
i=0
while [ "$i" -lt 499 ]; do
  i=$((i + 1))
  jq --arg t "t$i" '.title = $t' "$template" > "$DIR/$(printf '%010d-%016x.json' "$((1700000000 + i))" "$i")"
done
FYD_NOTIFY_LOST_COUNT=0
notify default ONE-TOO-MANY b
t_assert_eq "full: 500 waiting + a new one -> rc 2" 2 "$RC"
t_assert_eq "full: 500 still" 500 "$(spooled)"
t_assert_eq "full: the log line 'lost spool_full'" 1 "$(count_of 'metal-notify: lost spool_full' "$ERR")"
t_assert_eq "full: dropped_count 1" 1 "$(notify_spool_dropped_count)"
t_assert_eq "full: LOST_COUNT 1" 1 "$FYD_NOTIFY_LOST_COUNT"

# ====================================================================== the same notice is one item whatever the footer (property 5)
fresh; NOTIFY_FAKE_CODE=503
uptime_is 99.5; notify default 'same' 'same body'
uptime_is 99.6; notify default 'same' 'same body'
uptime_is 99.7; notify default 'same' 'same body'
t_assert_eq "bundle: 3 failures with 3 different footers = 1 item" 1 "$(spooled)"
t_assert_eq "bundle: repeat_count 3" 3 "$(jq -r .repeat_count "$(first_item)")"
t_assert_eq "bundle: the kept body has no footer and no backlog line" "same body" "$(jq -r .body "$(first_item)")"
t_assert_eq "bundle: the 3 puts did carry the footer" "[Uptime] 99.7%" "$(notify_fake_put_field 3 body | tail -n 1)"

# ====================================================================== the next notice that gets through carries the backlog (property 7)
fresh; NOTIFY_FAKE_CODE=503
notify default 'W-OLD' 'b1'; notify default 'W-NEW' 'b2'
backdate "$(item_path W-OLD b1)" 7200; backdate "$(item_path W-NEW b2)" 3600
oldest_epoch="$(notify_spool_oldest_epoch)"
notify_fake_reset_rec; NOTIFY_FAKE_CODE=204
notify default 'FRESH' 'fresh body'
t_assert_eq "backlog: the new notice and the two resent = 3 puts" 3 "$(puts)"
t_assert_eq "backlog: the spool is empty after" 0 "$(spooled)"
expect_note="（送れずに溜まっている知らせ 2 件・最も古いもの $(notify_text_format_jst "$oldest_epoch") JST。続けて送り直します）"
t_assert_eq "backlog: the first put is the new notice with the 2-item line after its body" "fresh body${NL}$expect_note" "$(notify_fake_put_field 1 body)"
t_assert_eq "backlog: the line shows a date and a time" 1 "$([[ "$expect_note" =~ 最も古いもの\ [0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}\ JST ]] && echo 1 || echo 0)"
t_assert_eq "backlog: then the oldest first" "【通常】W-OLD 【通常】W-NEW" "$(notify_fake_put_field 2 title) $(notify_fake_put_field 3 title)"
t_assert_eq "backlog: a resent notice starts with the late line (2 of 2)" 2 "$(for n in 2 3; do notify_fake_put_field "$n" body | head -n 1 | grep -c '^（遅れ: 元は [0-9-]* [0-9:]* JST）$'; done | paste -sd+ - | bc)"
t_assert_eq "backlog: the resent body follows the late line" "b1" "$(notify_fake_put_field 2 body | sed -n 2p)"
t_assert_eq "backlog: 2 flushed lines in the log" 2 "$(count_of 'metal-notify: flushed 204' "$LOGGER")"

# a resent notice that may have been delivered says so (property 6); one that was not placed does not
for row in "curl_28|1" "curl_52|1" "http_500|1" "http_503|0" "curl_6|0"; do
  IFS='|' read -r word dup <<< "$row"
  fresh
  case "$word" in curl_28) NOTIFY_FAKE_CURL_RC=28 ;; curl_52) NOTIFY_FAKE_CURL_RC=52 ;; http_500) NOTIFY_FAKE_CODE=500 ;; http_503) NOTIFY_FAKE_CODE=503 ;; curl_6) NOTIFY_FAKE_CURL_RC=6 ;; esac
  notify default "D-$word" "b"
  NOTIFY_FAKE_CODE=204; NOTIFY_FAKE_CURL_RC=0; notify_fake_reset_rec
  notify default 'trigger' 'b'
  late_line="$(notify_fake_put_field 2 body | head -n 1)"
  t_assert_eq "late line after $word: it is the late line" 1 "$(printf '%s' "$late_line" | grep -c '^（遅れ: 元は ')"
  t_assert_eq "late line after $word: 'duplicate' note is $dup" "$dup" "$(printf '%s' "$late_line" | grep -c '・重複の恐れ）$')"
done
fresh; NOTIFY_FAKE_CODE=503; notify default 'R' 'b'; notify default 'R' 'b'; notify default 'R' 'b'
NOTIFY_FAKE_CODE=204; notify_fake_reset_rec; notify default 'trigger' 'b'
t_assert_eq "late line: a repeated item says how often and the last time" 1 "$(notify_fake_put_field 2 body | head -n 1 | grep -c '^（遅れ: 元は [0-9-]* [0-9:]* JST・同じ知らせ 3 回・最後 [0-9:]*）$')"

# the dropped count rides on the next notice and is reset only when that notice got a 204
fresh; printf '3\n' > "$DIR/dropped_count"; NOTIFY_FAKE_CODE=503; notify default 'D1' 'b'
t_assert_eq "dropped: a failed notice keeps dropped_count" 3 "$(notify_spool_dropped_count)"
fresh; printf '3\n' > "$DIR/dropped_count"; notify default 'D2' 'd2 body'
t_assert_eq "dropped: the 204 notice carries the line" "d2 body${NL}（溜めが一杯か古すぎて捨てた知らせ 3 件）" "$(notify_fake_put_field 1 body)"
t_assert_eq "dropped: reset to 0 after the 204" 0 "$(notify_spool_dropped_count)"
fresh; printf '1\n' > "$DIR/dropped_count"; queue Q1 b 100 http_503; notify default 'D3' 'd3 body'
t_assert_eq "dropped+backlog: both lines" 2 "$(notify_fake_put_field 1 body | sed -n '2,$p' | grep -c -E '^（送れずに溜まっている知らせ 1 件|^（溜めが一杯か古すぎて捨てた知らせ 1 件）$')"

# the inline flush: at most 5, and it stops at the first failure that hits everything
fresh; for n in 1 2 3 4 5 6 7; do queue "I$n" b $((1000 - n)) http_503; done
notify default 'trigger' 'b'
t_assert_eq "inline flush: 1 + 5 puts" 6 "$(puts)"
t_assert_eq "inline flush: 2 of 7 still wait" 2 "$(spooled)"
fresh; for n in 1 2 3; do queue "J$n" b $((1000 - n)) http_503; done
notify_fake_queue_codes 204 503
notify default 'trigger' 'b'
t_assert_eq "inline flush: a 503 stops it (1 + 1 puts)" 2 "$(puts)"
t_assert_eq "inline flush: 3 wait" 3 "$(spooled)"

# ====================================================================== the inline resend leaves out the expired too (property 11; review-1 type A)
# one entry for sending again: the resend right after a 204 drops the items older than the age limit first, as the cron does
fresh; queue EXPIRED-IN 'old body' $((FYD_NOTIFY_SPOOL_MAX_AGE_DAYS * 86400 + 1)) http_503
notify default 'NEW-IN' 'new body'
t_assert_eq "inline expired: rc 0" 0 "$RC"
t_assert_eq "inline expired: one put (the new notice only)" 1 "$(puts)"
t_assert_eq "inline expired: that put is the new notice" "【通常】NEW-IN" "$(notify_fake_put_field 1 title)"
t_assert_eq "inline expired: gone, not in rejected/ or corrupt/" "0 0 0" "$(spooled) $(notify_spool_count_dir rejected) $(notify_spool_count_dir corrupt)"
t_assert_eq "inline expired: dropped_count 1" 1 "$(notify_spool_dropped_count)"
t_assert_eq "inline expired: one 'dropped expired' line on stderr" 1 "$(count_of 'metal-notify: dropped expired' "$ERR")"
t_assert_eq "inline expired: no 'flushed' line" 0 "$(count_of 'metal-notify: flushed' "$ERR")"
# an item 60 s younger than the limit is still sent again inline
fresh; queue YOUNG-IN 'young body' $((FYD_NOTIFY_SPOOL_MAX_AGE_DAYS * 86400 - 60)) http_503
notify default 'NEW-IN2' 'b'
t_assert_eq "inline not expired: 2 puts, nothing waits, dropped_count 0" "2 0 0" "$(puts) $(spooled) $(notify_spool_dropped_count)"

# ====================================================================== items moved aside ride on the next notice (spec 7; review-1 type B)
ASIDE_LINE_1='（送れずに脇へ移した知らせ 1 件。notify-report.sh で見られます）'
# the review's reproduction: A waits (503) -> B gets a 204, the resent A a 400 (rejected/) -> C carries the line
fresh; NOTIFY_FAKE_CODE=503; notify default A 'a body'
NOTIFY_FAKE_CODE=204; notify_fake_queue_codes 204 400; notify default B 'b body'
t_assert_eq "aside: A is in rejected/, nothing waits" "1 0" "$(notify_spool_count_dir rejected) $(spooled)"
notify_fake_reset_rec; notify default C 'c body'
t_assert_eq "aside (rejected/): the next 204 notice carries the line" "c body${NL}$ASIDE_LINE_1" "$(notify_fake_put_field 1 body)"
notify_fake_reset_rec; notify default C2 'c2 body'
t_assert_eq "aside: the line stays while the item stays (no reset)" "c2 body${NL}$ASIDE_LINE_1" "$(notify_fake_put_field 1 body)"
fresh; mkdir "$DIR/corrupt"; : > "$DIR/corrupt/1700000000-aaaaaaaaaaaaaaaa.json"; notify default K 'k body'
t_assert_eq "aside (corrupt/): the next 204 notice carries the line" "k body${NL}$ASIDE_LINE_1" "$(notify_fake_put_field 1 body)"
fresh; mkdir "$DIR/corrupt" "$DIR/rejected"; : > "$DIR/corrupt/1700000000-aaaaaaaaaaaaaaaa.json"; : > "$DIR/corrupt/1700000001-aaaaaaaaaaaaaaab.json"
: > "$DIR/rejected/1700000002-bbbbbbbbbbbbbbbb.json"; printf '2\n' > "$DIR/dropped_count"; queue Q-ASIDE b 100 http_503
notify default K3 'k3 body'
t_assert_eq "aside: backlog, dropped, then the aside line with the sum of both dirs (3)" \
  "1|（溜めが一杯か古すぎて捨てた知らせ 2 件）|（送れずに脇へ移した知らせ 3 件。notify-report.sh で見られます）" \
  "$(notify_fake_put_field 1 body | sed -n 2p | grep -c '^（送れずに溜まっている知らせ 1 件')|$(notify_fake_put_field 1 body | sed -n 3p)|$(notify_fake_put_field 1 body | sed -n 4p)"
fresh; mkdir "$DIR/corrupt" "$DIR/rejected"; notify default K0 'k0 body'
t_assert_eq "aside: empty rejected/ and corrupt/ add nothing" "k0 body" "$(notify_fake_put_field 1 body)"

# ====================================================================== priority that is not one of the five
for prio in screaming '' HIGH; do
  fresh; notify "$prio" 'T' 'b'
  t_assert_eq "unknown priority '$prio': sent as default (通常)" "【通常】T" "$(notify_fake_put_field 1 title)"
  t_assert_eq "unknown priority '$prio': one log line" 1 "$(count_of 'metal-notify: put priority_defaulted' "$ERR")"
  t_assert_eq "unknown priority '$prio': rc 0" 0 "$RC"
done
fresh; NOTIFY_FAKE_CODE=503; notify screaming 'T' 'b'
t_assert_eq "unknown priority: kept as default" default "$(jq -r .priority "$(first_item)")"

# ====================================================================== dry: no put, no item (property 13)
for live in UNSET '' 0 yes true TRUE ' 1'; do
  fresh; if [ "$live" = UNSET ]; then unset FY_LIVE; else FY_LIVE="$live"; fi
  notify high 'T-dry' 'b-dry'
  t_assert_eq "dry FY_LIVE=[$live]: rc 0" 0 "$RC"
  t_assert_eq "dry FY_LIVE=[$live]: 0 puts" 0 "$(puts)"
  t_assert_eq "dry FY_LIVE=[$live]: nothing kept" 0 "$(spooled)"
  t_assert_eq "dry FY_LIVE=[$live]: the spool dir is empty" "" "$(ls -A "$DIR")"
  t_assert_eq "dry FY_LIVE=[$live]: the DRY line" 1 "$(grep -c '^DRY: would notify ' "$ERR")"
  t_assert_eq "dry FY_LIVE=[$live]: no counts" "0 0" "$FYD_NOTIFY_SENT_COUNT $FYD_NOTIFY_LOST_COUNT"
done

# ====================================================================== exactly three arguments, live or dry (the 64)
for mode in live dry; do
  for args in "" "high" "high T" "high T b extra" "--strict high T b" "high T b c d"; do
    fresh; if [ "$mode" = dry ]; then unset FY_LIVE; fi
    # shellcheck disable=SC2086
    set -- $args; notify "$@"
    t_assert_eq "args ($mode) [$args]: rc 64" 64 "$RC"
    t_assert_eq "args ($mode) [$args]: 0 puts, nothing kept" "0 0" "$(puts) $(spooled)"
    t_assert_eq "args ($mode) [$args]: the log line 'lost bad_args'" 1 "$(count_of 'metal-notify: lost bad_args' "$ERR")"
    t_assert_eq "args ($mode) [$args]: LOST_COUNT 1" 1 "$FYD_NOTIFY_LOST_COUNT"
  done
done
fresh; notify high 'T' 'b' 'c'; t_assert_eq "args: the usage error names the rule" 1 "$(grep -c 'exactly 3 arguments' "$ERR")"

# ====================================================================== the counts add up over a run in one shell
fresh; NOTIFY_FAKE_CODE=204; fyd_notify default A b 2>/dev/null; NOTIFY_FAKE_CODE=503; fyd_notify default B b 2>/dev/null
rm -rf "${DIR:?}"; fyd_notify default C b 2>/dev/null; fyd_notify default 2>/dev/null
t_assert_eq "counts: 204 + kept = 2 sent; lost + bad args = 2 lost" "2 2" "$FYD_NOTIFY_SENT_COUNT $FYD_NOTIFY_LOST_COUNT"

# ====================================================================== the log never holds text, token or URL
fresh; NOTIFY_FAKE_CODE=503
notify default 'SECRET-TITLE-9f3' 'SECRET-BODY-9f3'; NOTIFY_FAKE_CODE=204; notify default 'SECRET-TITLE-2c1' 'SECRET-BODY-2c1'
cat "$ERR" >> "$NOTIFY_FAKE_REC/all-stderr.txt"
for needle in SECRET-TITLE SECRET-BODY "$NOTIFY_FAKE_TOKEN" "$NOTIFY_FAKE_URL" ops.example.invalid; do
  t_assert_eq "log: '$needle' is not in logger" 0 "$(count_of "$needle" "$LOGGER")"
  t_assert_eq "log: '$needle' is not on stderr" 0 "$(count_of "$needle" "$ERR")"
  t_assert_eq "log: '$needle' is not in the spool files" 0 "$(grep -l -F -- "$needle" "$DIR"/*.json 2>/dev/null | wc -l | tr -d ' ')"
done
t_assert_eq "log: every logger line starts with the tag" 0 "$(grep -v -c -- '^-t metal-notify metal-notify: ' "$LOGGER")"

# ====================================================================== notify_send_spooled_file alone
fresh; queue S1 'sb' 60 http_503
NOTIFY_FAKE_CODE=503; out="$(notify_send_spooled_file "$(first_item)")"; rc=$?
t_assert_eq "spooled file: a 503 -> rc 1 and the word on the last line" "1 http_503" "$rc $out"
NOTIFY_FAKE_CODE=204; out="$(notify_send_spooled_file "$(first_item)")"; rc=$?
t_assert_eq "spooled file: a 204 -> rc 0, nothing printed" "0 " "$rc $out"
t_assert_eq "spooled file: it does not remove the item (the flush does)" 1 "$(spooled)"

# ====================================================================== no lib: a live fyd_notify does not pretend
nolib="$TMP_ROOT/nolib/scripts/lib"; mkdir -p "$nolib"; cp "$SCRIPTS_UNDER_TEST/lib/side-effects.sh" "$nolib/"
fresh
out="$(FY_LIVE=1 bash -c ". '$nolib/side-effects.sh'; fyd_notify high T b; echo rc=\$? lost=\$FYD_NOTIFY_LOST_COUNT" 2>&1)"
t_assert_eq "no lib: live -> 'metal-notify: lost no_lib', rc 2, LOST_COUNT 1" "metal-notify: lost no_lib${NL}rc=2 lost=1" "$out"
out="$(env -u FY_LIVE bash -c ". '$nolib/side-effects.sh'; fyd_notify high T b; echo rc=\$?" 2>&1)"
t_assert_eq "no lib: dry still answers DRY and 0" "1 1" "$(printf '%s\n' "$out" | grep -c '^DRY: would notify ') $(printf '%s\n' "$out" | grep -c '^rc=0$')"
t_assert_eq "no lib: puts" 0 "$(puts)"

t_summary "notify-send"
