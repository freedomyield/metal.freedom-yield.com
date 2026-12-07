#!/usr/bin/env bash
# tests/notify-send/test-notify-flush.sh — contract of scripts/notify-flush.sh and notify_spool_flush (spec 5.3, 5.4, 7; properties 4, 6, 11, 12, 13).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. The script runs against a temp spool with a fake curl/logger/stat; nothing leaves the machine.
# NOTIFY_SCRIPTS_UNDER_TEST=<dir> tries another copy of scripts/ (the mutation net uses it).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS_UNDER_TEST="${NOTIFY_SCRIPTS_UNDER_TEST:-$REPO_ROOT/scripts}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"

. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
TMP_ROOT="$(tg_make_tmpdir notify-flush-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup_all() { notify_fake_cleanup; chmod -R u+rwx "$TMP_ROOT" 2>/dev/null; tg_remove_tmpdir "$TMP_ROOT"; }
trap cleanup_all EXIT
notify_fake_setup "$TMP_ROOT"
ROOT="$TMP_ROOT/root"
mkdir -p "$ROOT/scripts/lib" "$ROOT/public/api"
for lib in side-effects notify-config notify-text notify-put notify-spool notify-send; do cp "$SCRIPTS_UNDER_TEST/lib/$lib.sh" "$ROOT/scripts/lib/$lib.sh"; done
cp "$SCRIPTS_UNDER_TEST/notify-flush.sh" "$ROOT/scripts/notify-flush.sh"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/notify-send.sh"
FLUSH="$ROOT/scripts/notify-flush.sh"
PATH="$NOTIFY_FAKE_PATH"
DIR="$FYD_NOTIFY_SPOOL_DIR"
ERR="$NOTIFY_FAKE_REC/stderr.txt"
RC=0

fresh() {
  chmod -R u+rwx "$DIR" 2>/dev/null; rm -rf "${DIR:?}"; mkdir -p "$DIR"; chmod 700 "$DIR"
  notify_fake_reset_rec
  chmod u+rwx "$FYD_NOTIFY_CONF_DIR" 2>/dev/null; mkdir -p "$FYD_NOTIFY_CONF_DIR"; notify_fake_write_conf
  NOTIFY_FAKE_CODE=204; NOTIFY_FAKE_CURL_RC=0
}
# flush — the script as cron runs it (a child process); sets RC, stderr to $ERR
flush() { env FY_LIVE=1 bash "$FLUSH" > /dev/null 2> "$ERR"; RC=$?; }
iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
touch_stamp() { date -d "@$1" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$1" +%Y%m%d%H%M.%S; }
item_path() { local key; key="$(notify_spool_key default "$1" "b-$1")"; printf '%s' "$DIR"/*-"${key:0:16}".json; }
backdate() { # <item path> <seconds ago>
  local path="$1" epoch iso key
  epoch=$(($(date +%s) - $2)); iso="$(iso_of "$epoch")"; key="${path##*-}"
  jq --arg t "$iso" '.queued_at_utc = $t | .last_at_utc = $t' "$path" > "$path.new" && mv "$path.new" "$DIR/$epoch-$key" && { [ "$path" = "$DIR/$epoch-$key" ] || rm -f "$path"; }
}
# queue <title> <seconds ago> [word] — a waiting item (body "b-<title>"), the oldest has the biggest age
queue() { notify_spool_store default "$1" "b-$1" "${3:-http_503}" && backdate "$(item_path "$1")" "$2"; }
# mode_of <path> — the 3 low octal digits of the permission bits
mode_of() { local m; m="$(stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1")"; printf '%s' "${m: -3}"; }
puts() { notify_fake_put_count; }
spooled() { notify_fake_spool_count; }
has_item() { [ -e "$(item_path "$1")" ] && echo 1 || echo 0; }
dir_listing_sha() { (cd "$DIR" && find . -type f | LC_ALL=C sort | while read -r f; do shasum -a 256 "$f"; done | shasum -a 256 | cut -d' ' -f1); }

# ====================================================================== stops at the first failure that hits every item (property 4)
fresh; queue A 300; queue B 200; queue C 100
notify_fake_queue_codes 204 503
flush
t_assert_eq "503 on the 2nd: exit 0" 0 "$RC"
t_assert_eq "503 on the 2nd: 2 puts (the 3rd is not tried)" 2 "$(puts)"
t_assert_eq "503 on the 2nd: A is gone" 0 "$(has_item A)"
t_assert_eq "503 on the 2nd: B and C wait" "1 1" "$(has_item B) $(has_item C)"
t_assert_eq "503 on the 2nd: B records the failure (attempts 2, http_503)" "2 http_503" "$(jq -r '"\(.attempts) \(.last_failure)"' "$(item_path B)")"
t_assert_eq "503 on the 2nd: C is untouched (attempts 1)" 1 "$(jq -r .attempts "$(item_path C)")"
t_assert_eq "503 on the 2nd: the log says flushed once and spooled http_503" "1 1" "$(grep -c 'metal-notify: flushed 204' "$ERR") $(grep -c 'metal-notify: spooled http_503' "$ERR")"
t_assert_eq "503 on the 2nd: the lock is given back" 0 "$([ -d "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"
# every failure that hits all items stops at the first
for row in "401|0" "404|0" "405|0" "503|0" "507|0" "500|0" "204|6" "204|28" "204|7"; do
  IFS='|' read -r code curl_rc <<< "$row"
  fresh; queue A 300; queue B 200; queue C 100
  NOTIFY_FAKE_CODE="$code"; NOTIFY_FAKE_CURL_RC="$curl_rc"
  flush
  t_assert_eq "stop on code $code curl $curl_rc: 1 put, 3 wait" "1 3" "$(puts) $(spooled)"
done
# a failure in the middle that is ambiguous marks the item
fresh; queue A 300; NOTIFY_FAKE_CURL_RC=28; flush
t_assert_eq "curl 28 on a resend: maybe_delivered becomes true, last_failure curl_28" "true curl_28" "$(jq -r '"\(.maybe_delivered) \(.last_failure)"' "$(item_path A)")"

# ====================================================================== a failure that depends on the item moves it aside and goes on (property 4)
fresh; queue A 300; queue B 200; queue C 100
notify_fake_queue_codes 204 400 204
flush
t_assert_eq "400 on the 2nd: 3 puts" 3 "$(puts)"
t_assert_eq "400 on the 2nd: nothing waits" 0 "$(spooled)"
t_assert_eq "400 on the 2nd: B is in rejected/" 1 "$([ -e "$(printf '%s' "$DIR"/rejected/*-"$(notify_spool_key default B b-B | cut -c1-16)".json)" ] && echo 1 || echo 0)"
t_assert_eq "400 on the 2nd: one file in rejected/" 1 "$(notify_spool_count_dir rejected)"
t_assert_eq "400 on the 2nd: the log says dropped rejected_http_400" 1 "$(grep -c 'metal-notify: dropped rejected_http_400' "$ERR")"
fresh; queue A 300; queue B 200
notify_fake_queue_codes 413 204
flush
t_assert_eq "413 on the 1st: goes on, the 2nd is sent" "2 0 1" "$(puts) $(spooled) $(notify_spool_count_dir rejected)"

# ====================================================================== a broken file is moved aside, never sent, never deleted (property 4)
fresh
now_e="$(date +%s)"
printf 'this is not json' > "$DIR/$((now_e - 3000))-aaaaaaaaaaaaaaaa.json"
jq -n '{schema:"something.else",schema_version:1}' > "$DIR/$((now_e - 2999))-bbbbbbbbbbbbbbbb.json"
queue GOOD 100; jq 'del(.attempts)' "$(item_path GOOD)" > "$DIR/$((now_e - 2998))-cccccccccccccccc.json"
queue GOOD2 50
flush
t_assert_eq "corrupt: only the 2 good items were sent" 2 "$(puts)"
t_assert_eq "corrupt: the bad files are in corrupt/, kept" 3 "$(notify_spool_count_dir corrupt)"
t_assert_eq "corrupt: nothing counted is left" 0 "$(spooled)"
t_assert_eq "corrupt: the broken text is still there (not deleted)" "this is not json" "$(cat "$DIR/corrupt/$((now_e - 3000))-aaaaaaaaaaaaaaaa.json")"
t_assert_eq "corrupt: the log says dropped corrupt (3 times)" 3 "$(grep -c 'metal-notify: dropped corrupt' "$ERR")"

# the sub dirs take the spool's umask (a setgid spool dir = the validator host: 770), so the other writer can use them
# (the setgid bit is simulated: a sandbox may drop it from a real dir)
fresh
notify_spool_is_setgid() { return 0; }
printf 'not json' > "$DIR/$(($(date +%s) - 3000))-aaaaaaaaaaaaaaaa.json"
( umask 022; notify_spool_flush 5 notify_send_spooled_file > /dev/null 2>&1 )
t_assert_eq "corrupt: the corrupt/ dir is 770 (the spool's umask 007) even when the caller's umask is 022" 770 "$(mode_of "$DIR/corrupt")"
fresh
notify_spool_is_setgid() { return 1; }
printf 'not json' > "$DIR/$(($(date +%s) - 3000))-aaaaaaaaaaaaaaaa.json"
( umask 022; notify_spool_flush 5 notify_send_spooled_file > /dev/null 2>&1 )
t_assert_eq "corrupt: without setgid the corrupt/ dir is 700 (umask 077)" 700 "$(mode_of "$DIR/corrupt")"
unset -f notify_spool_is_setgid
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/notify-spool.sh"

# ====================================================================== what a resent notice looks like (properties 6, 7)
fresh; queue LATE 3600 http_503
flush
t_assert_eq "late: one put" 1 "$(puts)"
t_assert_eq "late: the title is the original with the priority word" "【通常】LATE" "$(notify_fake_put_field 1 title)"
t_assert_eq "late: the body starts with the late line and then the body" "1 b-LATE" "$(notify_fake_put_field 1 body | head -n 1 | grep -c '^（遅れ: 元は [0-9-]* [0-9:]* JST）$') $(notify_fake_put_field 1 body | sed -n 2p)"
fresh; notify_spool_store low LOWT b-LOWT http_503; backdate "$(printf '%s' "$DIR"/*.json)" 10; flush
t_assert_eq "late: the priority word of the item is kept (低)" "【低】LOWT" "$(notify_fake_put_field 1 title)"
fresh; queue DUP 100 curl_28; flush
t_assert_eq "late: an item that may have been delivered says so" 1 "$(notify_fake_put_field 1 body | head -n 1 | grep -c '・重複の恐れ）$')"
fresh; queue NODUP 100 http_503; flush
t_assert_eq "late: an item that was not placed does not" 0 "$(notify_fake_put_field 1 body | head -n 1 | grep -c '・重複の恐れ')"
t_assert_eq "late: no backlog line on a resent notice" 0 "$(notify_fake_put_field 1 body | grep -c '送れずに溜まっている')"

# ====================================================================== the cron limit
fresh
queue SEED 100
seed="$(printf '%s' "$DIR"/*.json)"
i=0
while [ "$i" -lt 54 ]; do
  i=$((i + 1))
  jq --arg t "t$i" '.title = $t' "$seed" > "$DIR/$(printf '%010d-%016x.json' "$(($(date +%s) - 5000 + i))" "$i")"
done
t_assert_eq "limit: 55 wait" 55 "$(spooled)"
flush
t_assert_eq "limit: the cron sends at most 50 ($FYD_NOTIFY_CRON_FLUSH_MAX)" "50 5" "$(puts) $(spooled)"
t_assert_eq "limit: the function prints how many it sent" 3 "$(notify_spool_flush 3 notify_send_spooled_file 2>/dev/null)"
# the function's own limit and the empty spool
fresh; queue A 300; queue B 200; queue C 100
t_assert_eq "limit: a flush of 2 sends 2 of 3" "2 1" "$(notify_spool_flush 2 notify_send_spooled_file 2>/dev/null) $(spooled)"
fresh
t_assert_eq "limit: an empty spool prints 0" 0 "$(notify_spool_flush 5 notify_send_spooled_file 2>/dev/null)"

# ====================================================================== not live: nothing (property 13)
fresh; queue A 300; queue B 200
before="$(dir_listing_sha)"
for live in UNSET '' 0 yes; do
  if [ "$live" = UNSET ]; then env -u FY_LIVE bash "$FLUSH" > /dev/null 2> "$ERR"; RC=$?; else env FY_LIVE="$live" bash "$FLUSH" > /dev/null 2> "$ERR"; RC=$?; fi
  t_assert_eq "dry [$live]: exit 0" 0 "$RC"
  t_assert_eq "dry [$live]: 0 puts" 0 "$(puts)"
  t_assert_eq "dry [$live]: the DRY line" 1 "$(grep -c '^DRY: would flush' "$ERR")"
  t_assert_eq "dry [$live]: the spool is byte for byte the same" "$before" "$(dir_listing_sha)"
done
# an expired item is not removed in a dry run either
fresh; queue OLDX $((FYD_NOTIFY_SPOOL_MAX_AGE_DAYS * 86400 + 100)); env -u FY_LIVE bash "$FLUSH" > /dev/null 2>&1
t_assert_eq "dry: an expired item stays" 1 "$(has_item OLDX)"

# ====================================================================== arguments
fresh; queue A 100
for args in "x" "--now" "a b"; do
  # shellcheck disable=SC2086
  env FY_LIVE=1 bash "$FLUSH" $args > /dev/null 2> "$ERR"; RC=$?
  t_assert_eq "args [$args]: exit 64" 64 "$RC"
done
t_assert_eq "args: nothing was sent" 0 "$(puts)"
env -u FY_LIVE bash "$FLUSH" x > /dev/null 2>&1; t_assert_eq "args (dry): exit 64 too" 64 "$?"

# ====================================================================== the age limit in the cron run (property 11)
fresh; queue EXPIRED $((FYD_NOTIFY_SPOOL_MAX_AGE_DAYS * 86400 + 5)); queue FRESH 100
flush
t_assert_eq "expired: only the fresh one is sent" 1 "$(puts)"
t_assert_eq "expired: the expired one is gone, not in rejected/ or corrupt/" "0 0 0" "$(has_item EXPIRED) $(notify_spool_count_dir rejected) $(notify_spool_count_dir corrupt)"
t_assert_eq "expired: dropped_count 1" 1 "$(notify_spool_dropped_count)"
t_assert_eq "expired: the log carries the title" 1 "$(grep -c 'metal-notify: dropped expired EXPIRED' "$ERR")"
t_assert_eq "expired: the sent notice is the fresh one" "【通常】FRESH" "$(notify_fake_put_field 1 title)"

# ====================================================================== the lock (property 12)
fresh; queue A 100; mkdir "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
flush
t_assert_eq "lock: a fresh lock -> exit 0, 0 puts, the item waits" "0 0 1" "$RC $(puts) $(spooled)"
t_assert_eq "lock: the other flush's lock is not removed" 1 "$([ -d "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"
touch -t "$(touch_stamp $(($(date +%s) - 601)))" "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
flush
t_assert_eq "lock: a 601 s old lock is taken over: the item is sent" "0 1 0" "$RC $(puts) $(spooled)"
t_assert_eq "lock: ... and given back" 0 "$([ -d "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"
fresh; queue A 100; touch -t "$(touch_stamp $(($(date +%s) - 590)))" "$DIR/.x"; mkdir "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"; touch -t "$(touch_stamp $(($(date +%s) - 590)))" "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
flush
t_assert_eq "lock: a 590 s old lock is still respected" "0 1" "$(puts) $(spooled)"

# ====================================================================== no spool dir / no lib
fresh; rm -rf "${DIR:?}"
flush
t_assert_eq "no spool dir: exit 0, 0 puts" "0 0" "$RC $(puts)"
nolib="$TMP_ROOT/nolib/scripts"; mkdir -p "$nolib/lib"; cp "$SCRIPTS_UNDER_TEST/lib/side-effects.sh" "$nolib/lib/"; cp "$SCRIPTS_UNDER_TEST/notify-flush.sh" "$nolib/"
env FY_LIVE=1 bash "$nolib/notify-flush.sh" > /dev/null 2> "$ERR"; RC=$?
t_assert_eq "no lib: exit 2 and 'lost no_lib'" "2 1" "$RC $(grep -c 'metal-notify: lost no_lib' "$ERR")"

t_summary "notify-flush"
