#!/usr/bin/env bash
# tests/notify-send/test-notify-spool.sh — contract of scripts/lib/notify-spool.sh (spec 5.3, 5.5, 6.7 (join 3), 7; properties 3, 5, 11, 12).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. A temp spool dir and a fake curl/logger/stat; nothing leaves the machine.
# NOTIFY_SCRIPTS_UNDER_TEST=<dir> tries another copy of scripts/ (the mutation net uses it).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPTS_UNDER_TEST="${NOTIFY_SCRIPTS_UNDER_TEST:-$REPO_ROOT/scripts}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"

. "$REPO_ROOT/tests/lib/tmpdir-guard.sh"
TMP_ROOT="$(tg_make_tmpdir notify-spool-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup_all() { notify_fake_cleanup; chmod -R u+rwx "$TMP_ROOT" 2>/dev/null; tg_remove_tmpdir "$TMP_ROOT"; }
trap cleanup_all EXIT
notify_fake_setup "$TMP_ROOT"
ROOT="$TMP_ROOT/root"
mkdir -p "$ROOT/scripts/lib"
for lib in notify-config notify-text notify-put notify-spool; do cp "$SCRIPTS_UNDER_TEST/lib/$lib.sh" "$ROOT/scripts/lib/$lib.sh"; done
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/notify-spool.sh"
PATH="$NOTIFY_FAKE_PATH"
DIR="$FYD_NOTIFY_SPOOL_DIR"

fresh() { chmod -R u+rwx "$DIR" 2>/dev/null; rm -rf "$DIR"; mkdir -p "$DIR"; chmod 700 "$DIR"; notify_fake_reset_rec; }
# first_item — path of the oldest counted item
first_item() { notify_spool_list | head -n 1; }
# mode_of <path> — octal permission bits
mode_of() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
# iso_of <epoch>, touch_stamp <epoch> — GNU date or BSD date
iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
touch_stamp() { date -d "@$1" +%Y%m%d%H%M.%S 2>/dev/null || date -r "$1" +%Y%m%d%H%M.%S; }
# item_path <title> — the item that holds that title (default priority, body "b-<title>")
item_path() { local key; key="$(notify_spool_key default "$1" "b-$1")"; printf '%s' "$DIR"/*-"${key:0:16}".json; }
# queue_item <title> <seconds ago> [word] — stores one item and moves its time back (name and times)
queue_item() {
  local path epoch iso key
  notify_spool_store default "$1" "b-$1" "${3:-http_503}" || return 1
  path="$(item_path "$1")"
  epoch=$(($(date +%s) - $2)); iso="$(iso_of "$epoch")"; key="${path##*-}"
  jq --arg t "$iso" '.queued_at_utc = $t | .last_at_utc = $t' "$path" > "$path.new" && mv "$path.new" "$DIR/$epoch-$key" && { [ "$path" = "$DIR/$epoch-$key" ] || rm -f "$path"; }
}

# --- one item: the file's name and keys (spec 5.3)
fresh
notify_spool_store high $'T "q" あ😀\n' $'line1\nline2 \\ \t日本語\n' http_503; t_assert_eq "store: rc 0" 0 "$?"
t_assert_eq "store: one counted item" 1 "$(notify_spool_count)"
item="$(first_item)"; name="${item##*/}"
t_assert_eq "store: the name is <epoch 10 digits>-<16 hex>.json" 1 "$([[ "$name" =~ ^[0-9]{10}-[0-9a-f]{16}\.json$ ]] && echo 1 || echo 0)"
t_assert_eq "store: keys" '["attempts","body","last_at_utc","last_failure","maybe_delivered","priority","queued_at_utc","repeat_count","schema","schema_version","title"]' "$(jq -c 'keys' "$item")"
t_assert_eq "store: schema" "metal.notify.spool" "$(jq -r .schema "$item")"
t_assert_eq "store: schema_version is the number 1" '1' "$(jq -c .schema_version "$item")"
t_assert_eq "store: repeat_count 1 (number)" '1' "$(jq -c .repeat_count "$item")"
t_assert_eq "store: attempts 1 (number)" '1' "$(jq -c .attempts "$item")"
t_assert_eq "store: priority" high "$(jq -r .priority "$item")"
t_assert_eq "store: last_failure" http_503 "$(jq -r .last_failure "$item")"
t_assert_eq "store: maybe_delivered is the boolean false for a not-placed word" 'false' "$(jq -c .maybe_delivered "$item")"
t_assert_eq "store: title round-trips exactly" $'T "q" あ😀\n'x "$(jq -j .title "$item"; printf x)"
t_assert_eq "store: body round-trips exactly" $'line1\nline2 \\ \t日本語\n'x "$(jq -j .body "$item"; printf x)"
t_assert_eq "store: queued_at_utc is an ISO time in Z" 1 "$([[ "$(jq -r .queued_at_utc "$item")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && echo 1 || echo 0)"
t_assert_eq "store: the name's epoch is queued_at_utc" "${name%%-*}" "$(notify_spool_item_epoch "$item" queued_at_utc)"
t_assert_eq "store: valid by the item check" 0 "$(notify_spool_item_is_valid "$item"; echo $?)"
t_assert_eq "store: mode 600 in a dir without setgid (umask 077)" 600 "$(mode_of "$item")"
t_assert_eq "store: no temp file is left" "" "$(find "$DIR" -maxdepth 1 -name '.tmp.*')"
t_assert_eq "store: no word of the item reached argv-like logs (logger is empty)" 0 "$([ -f "$NOTIFY_FAKE_REC/logger.log" ] && wc -l < "$NOTIFY_FAKE_REC/logger.log" | tr -d ' ' || echo 0)"

# --- maybe_delivered by the word (spec 7): only the known-not-placed words are false
for word in curl_28 curl_52 http_500 http_200 curl_56 bogus; do
  fresh; notify_spool_store default "T-$word" b "$word"
  t_assert_eq "maybe: $word is maybe_delivered true" true "$(jq -r .maybe_delivered "$(first_item)")"
done
for word in http_400 http_401 http_404 http_405 http_413 http_503 http_507 curl_6 curl_7 no_token bad_conf_perms too_long; do
  fresh; notify_spool_store default "T-$word" b "$word"
  t_assert_eq "maybe: $word is maybe_delivered false" false "$(jq -r .maybe_delivered "$(first_item)")"
done
fresh; notify_spool_store default T b 'bad word!'
t_assert_eq "word: an unsafe word is kept as 'unknown' (and maybe_delivered true)" "unknown true" "$(jq -r '"\(.last_failure) \(.maybe_delivered)"' "$(first_item)")"

# --- repeat: the same item is one file (property 5)
fresh
for _ in 1 2 3; do notify_spool_store default 'same title' 'same body' http_503; done
t_assert_eq "repeat: 3 stores of the same notice = 1 file" 1 "$(notify_spool_count)"
item="$(first_item)"
t_assert_eq "repeat: repeat_count 3" 3 "$(jq -r .repeat_count "$item")"
t_assert_eq "repeat: attempts 3" 3 "$(jq -r .attempts "$item")"
notify_spool_store default 'same title' 'other body' http_503
notify_spool_store default 'other title' 'same body' http_503
notify_spool_store high 'same title' 'same body' http_503
t_assert_eq "repeat: another body, title or priority is another file" 4 "$(notify_spool_count)"
t_assert_eq "repeat: the key has 64 hex of sha256 over priority, title, body" "$(printf 'default\nsame title\nsame body' | shasum -a 256 | cut -d' ' -f1)" "$(notify_spool_key default 'same title' 'same body')"
fresh
notify_spool_store default T b curl_28; notify_spool_store default T b http_503
t_assert_eq "repeat: maybe_delivered stays true after a later not-placed word" true "$(jq -r .maybe_delivered "$(first_item)")"
t_assert_eq "repeat: last_failure is the latest word" http_503 "$(jq -r .last_failure "$(first_item)")"
fresh
notify_spool_store default T b http_503; first_name="$(basename "$(first_item)")"; sleep 2; notify_spool_store default T b curl_28
t_assert_eq "repeat: the file keeps its name" "$first_name" "$(basename "$(first_item)")"
t_assert_eq "repeat: queued_at_utc is kept" "$(jq -r .queued_at_utc "$(first_item)")" "$(iso_of "${first_name%%-*}")"
t_assert_eq "repeat: last_at_utc moves on" 1 "$([ "$(jq -r .last_at_utc "$(first_item)")" != "$(jq -r .queued_at_utc "$(first_item)")" ] && echo 1 || echo 0)"
t_assert_eq "repeat: maybe_delivered true after a curl 28" true "$(jq -r .maybe_delivered "$(first_item)")"

# one clock read: the clock ticks a second on every call, yet the name's epoch and queued_at_utc must be the same instant
fresh
# the counter lives in a file: $(...) runs in a subshell, a variable would not survive it
tick_file="$TMP_ROOT/tick"; echo 1800000000 >"$tick_file"
notify_spool_tick() { local n; n=$(($(cat "$tick_file") + 1)); echo "$n" >"$tick_file"; echo "$n"; }
notify_spool_now_epoch() { notify_spool_tick; }
notify_spool_now_iso() { iso_of "$(notify_spool_tick)"; }
notify_spool_store default T b http_503; ticked_name="$(basename "$(first_item)")"
t_assert_eq "store: queued_at_utc is the file name's epoch even when the clock ticks between reads" "$(iso_of "${ticked_name%%-*}")" "$(jq -r .queued_at_utc "$(first_item)")"
t_assert_eq "store: last_at_utc is the same instant on a new item" "$(jq -r .queued_at_utc "$(first_item)")" "$(jq -r .last_at_utc "$(first_item)")"
unset -f notify_spool_tick
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/notify-spool.sh"

# --- the limit of 500 (property 3)
fresh
notify_spool_store default T b http_503
template="$(first_item)"
rm -f "$template"
i=0
while [ "$i" -lt 499 ]; do
  i=$((i + 1))
  jq -n --arg s "$FYD_NOTIFY_SPOOL_SCHEMA" --arg t "t$i" '{schema:$s,schema_version:1,queued_at_utc:"2023-11-14T22:13:20Z",last_at_utc:"2023-11-14T22:13:20Z",repeat_count:1,priority:"default",title:$t,body:"y",attempts:1,last_failure:"http_503",maybe_delivered:false}' > "$DIR/$(printf '%010d-%016x.json' "$((1700000000 + i))" "$i")"
done
t_assert_eq "limit: 499 waiting" 499 "$(notify_spool_count)"
notify_spool_store default NEW1 b-NEW1 http_503; t_assert_eq "limit: the 500th is kept (rc 0)" 0 "$?"
t_assert_eq "limit: 500 waiting" 500 "$(notify_spool_count)"
notify_spool_store default NEW2 b http_503; t_assert_eq "limit: the 501st is not kept (rc 1)" 1 "$?"
t_assert_eq "limit: still 500" 500 "$(notify_spool_count)"
t_assert_eq "limit: dropped_count 1" 1 "$(notify_spool_dropped_count)"
notify_spool_store default NEW3 b http_503
t_assert_eq "limit: dropped_count 2" 2 "$(notify_spool_dropped_count)"
notify_spool_store default NEW1 b-NEW1 http_503; t_assert_eq "limit: the same item as one that waits is merged even at 500 (rc 0)" 0 "$?"
t_assert_eq "limit: still 500 after the merge" 500 "$(notify_spool_count)"
t_assert_eq "limit: the merge went into repeat_count" 2 "$(jq -r .repeat_count "$(item_path NEW1)")"

# --- the dir must be a real, writable dir (property 3)
fresh
real_other="$TMP_ROOT/other-dir"; mkdir -p "$real_other"
rm -rf "$DIR"; ln -s "$real_other" "$DIR"
notify_spool_is_usable; t_assert_eq "dir: a link to a dir is not usable" 1 "$?"
notify_spool_store default T b http_503; t_assert_eq "dir: store into a link -> rc 1" 1 "$?"
t_assert_eq "dir: nothing was written through the link" "" "$(ls -A "$real_other")"
t_assert_eq "dir: count of a link is 0" 0 "$(notify_spool_count)"
rm -f "$DIR"; : > "$DIR"
notify_spool_is_usable; t_assert_eq "dir: a regular file is not usable" 1 "$?"
notify_spool_store default T b http_503; t_assert_eq "dir: store into a regular file -> rc 1" 1 "$?"
rm -f "$DIR"
notify_spool_is_usable; t_assert_eq "dir: a missing dir is not usable" 1 "$?"
notify_spool_store default T b http_503; t_assert_eq "dir: store into a missing dir -> rc 1" 1 "$?"
mkdir -p "$DIR"; chmod 500 "$DIR"
if [ "$(id -u)" != 0 ]; then
  notify_spool_is_usable; t_assert_eq "dir: a dir that cannot be written is not usable" 1 "$?"
  notify_spool_store default T b http_503; t_assert_eq "dir: store into a read-only dir -> rc 1" 1 "$?"
fi
chmod 700 "$DIR"
notify_spool_is_usable; t_assert_eq "dir: a real writable dir is usable" 0 "$?"

# --- what is counted (spec 5.5 (5))
fresh
notify_spool_store default T b http_503
: > "$DIR/.tmp.abc123"; mkdir "$DIR/.flush.lock" "$DIR/corrupt" "$DIR/rejected"; : > "$DIR/corrupt/1700000000-aaaaaaaaaaaaaaaa.json"; : > "$DIR/rejected/1700000000-bbbbbbbbbbbbbbbb.json"
printf '5\n' > "$DIR/dropped_count"
: > "$DIR/1700000000-AAAAAAAAAAAAAAAA.json"; : > "$DIR/170000000-aaaaaaaaaaaaaaaa.json"; : > "$DIR/1700000000-aaaaaaaaaaaaaaaa.json.bak"; : > "$DIR/readme.txt"
t_assert_eq "count: only <10 digits>-<16 hex>.json names" 1 "$(notify_spool_count)"
t_assert_eq "count: corrupt/ and rejected/ are counted on their own" "1 1" "$(notify_spool_count_dir corrupt) $(notify_spool_count_dir rejected)"
fresh
t_assert_eq "count: empty spool = 0" 0 "$(notify_spool_count)"
t_assert_eq "oldest: empty spool = nothing" "" "$(notify_spool_oldest_epoch)"
queue_item NEWER 3600; queue_item OLDER 7200
now_e="$(date +%s)"
oldest="$(notify_spool_oldest_epoch)"
t_assert_eq "oldest: the epoch of the oldest queued_at_utc (about 7200 s ago)" 1 "$([ "$oldest" -ge $((now_e - 7202)) ] && [ "$oldest" -le $((now_e - 7198)) ] && echo 1 || echo 0)"
t_assert_eq "list: oldest first" "OLDER NEWER" "$(for p in $(notify_spool_list); do jq -r .title "$p"; done | tr '\n' ' ' | sed 's/ $//')"

# --- the dropped count
fresh
t_assert_eq "dropped: 0 when there is no file" 0 "$(notify_spool_dropped_count)"
notify_spool_bump_dropped 1; notify_spool_bump_dropped 2
t_assert_eq "dropped: bumps add up" 3 "$(notify_spool_dropped_count)"
notify_spool_reset_dropped
t_assert_eq "dropped: reset goes to 0" 0 "$(notify_spool_dropped_count)"
printf 'abc\n' > "$DIR/dropped_count"; t_assert_eq "dropped: not a number = 0" 0 "$(notify_spool_dropped_count)"
printf '007\n' > "$DIR/dropped_count"; t_assert_eq "dropped: 007 is 7 (not octal)" 7 "$(notify_spool_dropped_count)"

# --- file mode follows the dir's shape (setgid = validator host: umask 007)
# The setgid bit is simulated by redefining the one function that asks for it (a sandbox may drop the bit from a real dir).
fresh
notify_spool_is_setgid() { return 0; }
notify_spool_store default T b http_503
t_assert_eq "mode: 660 for a setgid dir (umask 007)" 660 "$(mode_of "$(first_item)")"
notify_spool_bump_dropped 1
t_assert_eq "mode: the dropped_count file is 660 too" 660 "$(mode_of "$DIR/dropped_count")"
notify_spool_is_setgid() { return 1; }
fresh; notify_spool_store default T b http_503
t_assert_eq "mode: 600 for a dir without setgid (umask 077)" 600 "$(mode_of "$(first_item)")"
unset -f notify_spool_is_setgid
# . "$ROOT/..." again to get the real function back
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/notify-spool.sh"
chgrp "$(id -g)" "$DIR" 2>/dev/null
if chmod 2770 "$DIR" 2>/dev/null && [ -g "$DIR" ]; then
  fresh; chgrp "$(id -g)" "$DIR" 2>/dev/null; chmod 2770 "$DIR"
  notify_spool_store default T b http_503
  t_assert_eq "mode: 660 in a real setgid dir" 660 "$(mode_of "$(first_item)")"
else
  echo "SKIP  mode: this temp dir cannot take the setgid bit (the simulated cases above ran)"
fi

# --- the lock of a flush (property 12)
fresh
notify_spool_take_lock; t_assert_eq "lock: first take" 0 "$?"
t_assert_eq "lock: a dir named after the lock" 1 "$([ -d "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"
notify_spool_take_lock; t_assert_eq "lock: a fresh lock cannot be taken" 1 "$?"
notify_spool_release_lock
t_assert_eq "lock: release removes it" 0 "$([ -d "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"
notify_spool_take_lock; t_assert_eq "lock: can be taken again" 0 "$?"
now_e="$(date +%s)"
touch -t "$(touch_stamp $((now_e - 590)))" "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
notify_spool_take_lock; t_assert_eq "lock: 590 s old is not stale" 1 "$?"
touch -t "$(touch_stamp $((now_e - 601)))" "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
notify_spool_take_lock; t_assert_eq "lock: 601 s old is a leftover: retaken" 0 "$?"
t_assert_eq "lock: the retaken lock is new" 1 "$([ "$(( $(date +%s) - $(stat -c %Y "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" 2>/dev/null || stat -f %m "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME") ))" -lt 30 ] && echo 1 || echo 0)"
notify_spool_release_lock
# a flush with a fresh lock sends nothing and prints 0
fresh
queue_item L1 100
mkdir "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
SENDER_CALLS="$NOTIFY_FAKE_REC/sender-calls"; : > "$SENDER_CALLS"
count_sender() { echo "$1" >> "$SENDER_CALLS"; return 0; }
out="$(notify_spool_flush 5 count_sender)"
t_assert_eq "lock: flush with a fresh lock prints 0" 0 "$out"
t_assert_eq "lock: flush with a fresh lock calls the sender 0 times" 0 "$(wc -l < "$SENDER_CALLS" | tr -d ' ')"
t_assert_eq "lock: the item stays" 1 "$(notify_spool_count)"
touch -t "$(touch_stamp $(($(date +%s) - 601)))" "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME"
out="$(notify_spool_flush 5 count_sender)"
t_assert_eq "lock: flush over a 601 s old lock sends" 1 "$out"
t_assert_eq "lock: the flush gave the lock back" 0 "$([ -d "$DIR/$FYD_NOTIFY_FLUSH_LOCK_NAME" ] && echo 1 || echo 0)"

# --- the age limit (property 11)
fresh
limit=$((FYD_NOTIFY_SPOOL_MAX_AGE_DAYS * 86400))
queue_item "OLD-TITLE-xyz" $((limit + 1)); queue_item KEEP $((limit - 60))
notify_fake_reset_rec
notify_spool_drop_expired 2> "$NOTIFY_FAKE_REC/err"
t_assert_eq "expired: the item 14 days and 1 s old is gone" 0 "$([ -e "$(item_path OLD-TITLE-xyz)" ] && echo 1 || echo 0)"
t_assert_eq "expired: the item 60 s younger than the limit stays" 1 "$([ -e "$(item_path KEEP)" ] && echo 1 || echo 0)"
t_assert_eq "expired: dropped_count 1" 1 "$(notify_spool_dropped_count)"
t_assert_eq "expired: the log line carries the title (stderr)" "metal-notify: dropped expired OLD-TITLE-xyz" "$(cat "$NOTIFY_FAKE_REC/err")"
t_assert_eq "expired: the same line goes to logger" 1 "$(grep -c -F -- 'metal-notify: dropped expired OLD-TITLE-xyz' "$NOTIFY_FAKE_REC/logger.log")"
t_assert_eq "expired: the body is never in the log" 0 "$(cat "$NOTIFY_FAKE_REC/err" "$NOTIFY_FAKE_REC/logger.log" | grep -c -F 'b-OLD')"
notify_spool_drop_expired 2>/dev/null
t_assert_eq "expired: a second run changes nothing" 1 "$(notify_spool_dropped_count)"
# an item whose JSON is unreadable is judged by its name's epoch
fresh
old_epoch=$(($(date +%s) - limit - 100))
printf 'not json' > "$DIR/$old_epoch-aaaaaaaaaaaaaaaa.json"
notify_spool_drop_expired 2>/dev/null
t_assert_eq "expired: an unreadable item older than the limit by its name is dropped" 0 "$(notify_spool_count)"
t_assert_eq "expired: ... and counted" 1 "$(notify_spool_dropped_count)"

t_summary "notify-spool"
