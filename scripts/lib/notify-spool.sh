# shellcheck shell=bash
# scripts/lib/notify-spool.sh — the spool: notices that did not end in a 204 wait here, one JSON file each, and are sent again.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads and writes only the spool dir (FYD_NOTIFY_SPOOL_DIR or the default); no network, no AI call.
#
# Sourced, never executed; it does not change shell options (no `set`).
# Spec: docs/superpowers/specs/2026-11-30-notify-single-route-design.md 5.3, 5.4, 5.5, 6.7 (join 3), 7.
# One item = one file `<epoch 10 digits>-<first 16 hex of the repeat key>.json`, written to a temp name in the same dir and
# moved into place (a half-written item is never visible; the MTA / Maildir way). The send itself is not here: a flush
# is given the name of a function to call per item (it prints the failure word as its last line; rc 0 only for a 204).
# Order of safety (org 5.3): anything unexpected is kept (or moved to corrupt/ or rejected/, never deleted) except the
# two cases the spec names: an item older than the age limit, and a successful send.
# The log line writer lives here because the spool is the lowest part that logs; notify-send.sh uses it too.
#
# Where to connect: notify-send.sh (store / flush), notify-flush.sh (drop_expired / flush), notify-report.sh (read only).
# How to remove: delete this file with the route (spec 8).

NOTIFY_SPOOL_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/notify-config.sh
. "$NOTIFY_SPOOL_LIB_DIR/notify-config.sh"
# shellcheck source=scripts/lib/notify-put.sh
. "$NOTIFY_SPOOL_LIB_DIR/notify-put.sh"

# --- shapes of the spool (local to this file; the config table is pinned by its own test)
NOTIFY_SPOOL_FILE_PATTERN='^[0-9]{10}-[0-9a-f]{16}\.json$'
NOTIFY_SPOOL_WORD_PATTERN='^[A-Za-z0-9_]+$'
NOTIFY_SPOOL_TMP_PREFIX='.tmp.'
NOTIFY_SPOOL_REJECTED_DIR_NAME='rejected'
NOTIFY_SPOOL_CORRUPT_DIR_NAME='corrupt'
NOTIFY_SPOOL_SCHEMA_VERSION=1
NOTIFY_SPOOL_KEY_CHARS=16
NOTIFY_SPOOL_SECONDS_PER_DAY=86400
NOTIFY_SPOOL_FILE_BASE_MODE=0666
NOTIFY_SPOOL_UNKNOWN_WORD='unknown'
# how many items the last notify_spool_flush sent (a variable, because the function's stdout is its answer)
NOTIFY_SPOOL_FLUSHED=0

# notify_log_line <action> <word...> — "metal-notify: <action> <word>" to stderr and to logger (a missing logger changes nothing).
# No body, no title, no token, no URL goes through here (the one title: "dropped expired").
notify_log_line() {
  local line="$FYD_NOTIFY_LOG_TAG: $*"
  printf '%s\n' "$line" >&2
  if command -v logger >/dev/null 2>&1; then
    logger -t "$FYD_NOTIFY_LOG_TAG" "$line" >/dev/null 2>&1 || true
  fi
  return 0
}

# --- place

# notify_spool_dir — the spool dir (the one place override: FYD_NOTIFY_SPOOL_DIR).
notify_spool_dir() {
  printf '%s' "${FYD_NOTIFY_SPOOL_DIR:-$FYD_NOTIFY_SPOOL_DIR_DEFAULT}"
}

# notify_spool_is_usable — 0 only when the dir exists, is not a link, and can be written and entered.
notify_spool_is_usable() {
  local dir
  dir="$(notify_spool_dir)"
  [ -n "$dir" ] && [ -d "$dir" ] && [ ! -L "$dir" ] && [ -w "$dir" ] && [ -x "$dir" ]
}

# notify_spool_is_setgid — 0 when the spool dir has the setgid bit (the validator host's shape).
notify_spool_is_setgid() {
  [ -g "$(notify_spool_dir)" ]
}

# notify_spool_umask_value — the umask of the spool: the validator host's when the dir has the setgid bit, else the web host's
# (supervisor ruling: the dir's shape decides, no env).
notify_spool_umask_value() {
  if notify_spool_is_setgid; then printf '%s' "$FYD_NOTIFY_SPOOL_FILE_UMASK_VALIDATOR_HOST"; else printf '%s' "$FYD_NOTIFY_SPOOL_FILE_UMASK_WEB_HOST"; fi
}

# notify_spool_file_mode — the mode of a new spool file: 0666 minus that umask. mktemp makes 0600 whatever the umask.
notify_spool_file_mode() {
  printf '%o' "$((NOTIFY_SPOOL_FILE_BASE_MODE & ~(8#$(notify_spool_umask_value))))"
}

# notify_spool_now_epoch / notify_spool_now_iso — the clock, in one place.
notify_spool_now_epoch() { date +%s; }
notify_spool_now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }
# notify_spool_iso_of_epoch <epoch> — the same instant as notify_spool_now_iso prints (GNU date, then BSD date).
notify_spool_iso_of_epoch() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }

# notify_spool_is_item_name <file name> — 0 when it is a name the route counts and sends.
notify_spool_is_item_name() {
  [[ "${1:-}" =~ $NOTIFY_SPOOL_FILE_PATTERN ]]
}

# notify_spool_sha256 — sha256 of stdin as hex (sha256sum, else shasum -a 256); rc 1 when neither exists.
notify_spool_sha256() {
  local out
  if command -v sha256sum >/dev/null 2>&1; then
    out="$(sha256sum)" || return 1
  elif command -v shasum >/dev/null 2>&1; then
    out="$(shasum -a 256)" || return 1
  else
    return 1
  fi
  printf '%s' "${out%% *}"
}

# notify_spool_key <priority> <title> <body> — the repeat key: sha256(priority \n title \n body). The footer is never part of it.
notify_spool_key() {
  printf '%s\n%s\n%s' "$1" "$2" "$3" | notify_spool_sha256
}

# --- reading one item (jq; the text of a field comes out exactly, so a caller adds `; printf x` for a trailing newline)

# notify_spool_item_field <path> <key> — the field as exact text (a string as is, a number or boolean as jq prints it).
notify_spool_item_field() {
  jq -j --arg k "$2" '.[$k]' "$1" 2>/dev/null
}

# notify_spool_item_epoch <path> <key> — an ISO time field as epoch seconds; rc 1 when it is not readable.
notify_spool_item_epoch() {
  local epoch
  epoch="$(jq -r --arg k "$2" '.[$k] | fromdateiso8601' "$1" 2>/dev/null)" || return 1
  [[ "$epoch" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$epoch"
}

# notify_spool_item_is_valid <path> — 0 only when the file is JSON of this schema with every item of spec 5.3 in its type.
notify_spool_item_is_valid() {
  jq -e --arg schema "$FYD_NOTIFY_SPOOL_SCHEMA" --argjson version "$NOTIFY_SPOOL_SCHEMA_VERSION" --arg word "$NOTIFY_SPOOL_WORD_PATTERN" '
    type == "object" and .schema == $schema and .schema_version == $version
    and (.queued_at_utc | type == "string") and (.last_at_utc | type == "string")
    and ((.queued_at_utc | fromdateiso8601) | type == "number")
    and ((.last_at_utc | fromdateiso8601) | type == "number")
    and (.repeat_count | type == "number" and . >= 1 and . == floor)
    and (.attempts | type == "number" and . >= 1 and . == floor)
    and (.priority == "urgent" or .priority == "high" or .priority == "default" or .priority == "low" or .priority == "min")
    and (.title | type == "string") and (.body | type == "string")
    and (.last_failure | type == "string" and test($word))
    and (.maybe_delivered | type == "boolean")' "$1" >/dev/null 2>&1
}

# --- counting

# notify_spool_list — the item files of the dir, oldest first (the name starts with the epoch), one path per line.
notify_spool_list() {
  local dir path
  dir="$(notify_spool_dir)"
  for path in "$dir"/*; do
    [ -f "$path" ] && [ ! -L "$path" ] || continue
    notify_spool_is_item_name "${path##*/}" || continue
    printf '%s\n' "$path"
  done
}

# notify_spool_count — how many items wait (spec 5.5 (5): only <10 digits>-<16 hex>.json; .tmp.*, the lock, corrupt/, rejected/, dropped_count are not counted).
notify_spool_count() {
  local count=0 path
  notify_spool_is_usable || { echo 0; return 0; }
  while IFS= read -r path; do count=$((count + 1)); done < <(notify_spool_list)
  echo "$count"
}

# notify_spool_oldest_epoch — queued_at_utc of the oldest item as epoch seconds (its name's epoch when the time is unreadable); nothing when empty.
notify_spool_oldest_epoch() {
  local path name epoch
  notify_spool_is_usable || return 0
  path="$(notify_spool_list | head -n 1)"
  [ -n "$path" ] || return 0
  name="${path##*/}"
  epoch="$(notify_spool_item_epoch "$path" queued_at_utc)" || epoch="${name%%-*}"
  printf '%s' "$epoch"
}

# notify_spool_count_dir <name> — how many files sit in a sub dir of the spool (rejected, corrupt); 0 when it is not there.
notify_spool_count_dir() {
  local count=0 path
  for path in "$(notify_spool_dir)/$1"/*; do
    [ -f "$path" ] && count=$((count + 1))
  done
  echo "$count"
}

# notify_spool_aside_count — how many items were moved aside (rejected/ and corrupt/ together; they stay, so the number stays).
notify_spool_aside_count() {
  echo "$(($(notify_spool_count_dir "$NOTIFY_SPOOL_REJECTED_DIR_NAME") + $(notify_spool_count_dir "$NOTIFY_SPOOL_CORRUPT_DIR_NAME")))"
}

# --- the dropped count (a number in one file; shown to the operator, never used to decide a send)

# notify_spool_dropped_count — the number in dropped_count (0 when missing or not a number).
notify_spool_dropped_count() {
  local value path
  path="$(notify_spool_dir)/$FYD_NOTIFY_DROPPED_FILE_NAME"
  value="$(cat "$path" 2>/dev/null)" || value=0
  [[ "$value" =~ ^[0-9]+$ ]] || value=0
  echo "$((10#$value))"
}

# notify_spool__write_atomic <path> — stdin to <path> through a temp file in the same dir and mv; rc 1 when it cannot
# (and an empty stdin is a failure: a failed jq upstream must never replace an item with an empty file).
notify_spool__write_atomic() {
  local tmp
  tmp="$(mktemp "$(notify_spool_dir)/${NOTIFY_SPOOL_TMP_PREFIX}XXXXXX" 2>/dev/null)" || return 1
  if cat > "$tmp" && [ -s "$tmp" ] && chmod "$(notify_spool_file_mode)" "$tmp" && mv -f "$tmp" "$1"; then return 0; fi
  rm -f "$tmp"
  return 1
}

# notify_spool__set_dropped <number> — writes the dropped count.
notify_spool__set_dropped() {
  printf '%s\n' "$1" | notify_spool__write_atomic "$(notify_spool_dir)/$FYD_NOTIFY_DROPPED_FILE_NAME"
}

# notify_spool_bump_dropped <n> — adds n to the dropped count. A count lost to a race is allowed (spec 5.5 (3)).
notify_spool_bump_dropped() {
  notify_spool__set_dropped "$(($(notify_spool_dropped_count) + $1))"
}

# notify_spool_reset_dropped — the dropped count goes back to 0 (after a notice that carried it got a 204).
notify_spool_reset_dropped() {
  notify_spool__set_dropped 0
}

# --- putting one item in

# notify_spool__find <key chars> — the path of a valid item with that repeat key (oldest first); rc 1 when none.
notify_spool__find() {
  local path
  while IFS= read -r path; do
    case "${path##*/}" in
      *-"$1".json) notify_spool_item_is_valid "$path" && { printf '%s' "$path"; return 0; } ;;
    esac
  done < <(notify_spool_list)
  return 1
}

# notify_spool__merge <path> <word> <maybe true|false> — one more of the same item: repeat_count and attempts up, last time now,
# last_failure the new word, maybe_delivered stays true once true.
notify_spool__merge() {
  local json
  json="$(NOTIFY_SPOOL_ENV_NOW="$(notify_spool_now_iso)" NOTIFY_SPOOL_ENV_WORD="$2" NOTIFY_SPOOL_ENV_MAYBE="$3" \
    jq '.repeat_count += 1 | .attempts += 1 | .last_at_utc = env.NOTIFY_SPOOL_ENV_NOW | .last_failure = env.NOTIFY_SPOOL_ENV_WORD
        | .maybe_delivered = (.maybe_delivered or (env.NOTIFY_SPOOL_ENV_MAYBE == "true"))' "$1" 2>/dev/null)" || return 1
  printf '%s\n' "$json" | notify_spool__write_atomic "$1"
}

# notify_spool__render <priority> <title> <body> <word> <maybe> <epoch> — a new item as JSON on stdout (text through env, never argv);
# queued_at_utc / last_at_utc are the given epoch, so they always agree with the file name's epoch.
notify_spool__render() {
  local now
  now="$(notify_spool_iso_of_epoch "$6")" || return 1
  NOTIFY_SPOOL_ENV_PRIORITY="$1" NOTIFY_SPOOL_ENV_TITLE="$2" NOTIFY_SPOOL_ENV_BODY="$3" NOTIFY_SPOOL_ENV_WORD="$4" NOTIFY_SPOOL_ENV_MAYBE="$5" \
    jq -n --arg schema "$FYD_NOTIFY_SPOOL_SCHEMA" --argjson version "$NOTIFY_SPOOL_SCHEMA_VERSION" --arg now "$now" '{
      schema: $schema, schema_version: $version, queued_at_utc: $now, last_at_utc: $now, repeat_count: 1,
      priority: env.NOTIFY_SPOOL_ENV_PRIORITY, title: env.NOTIFY_SPOOL_ENV_TITLE, body: env.NOTIFY_SPOOL_ENV_BODY,
      attempts: 1, last_failure: env.NOTIFY_SPOOL_ENV_WORD, maybe_delivered: (env.NOTIFY_SPOOL_ENV_MAYBE == "true")}' 2>/dev/null
}

# notify_spool_store <priority> <title> <body> <word> — keep one notice that did not end in a 204.
# rc 0 = it is in the spool (new, or the same item's repeat_count went up); rc 1 = it could not be kept (the dir is not usable,
# 500 items already wait — then dropped_count goes up —, or jq / a hash tool is missing).
notify_spool_store() {
  local priority="$1" title="$2" body="$3" word="$4" maybe=false key existing final dir json queued_epoch
  notify_spool_is_usable || return 1
  command -v jq >/dev/null 2>&1 || return 1
  if notify_put_is_ambiguous "$word"; then maybe=true; fi
  [[ "$word" =~ $NOTIFY_SPOOL_WORD_PATTERN ]] || word="$NOTIFY_SPOOL_UNKNOWN_WORD"
  key="$(notify_spool_key "$priority" "$title" "$body")" || return 1
  key="${key:0:$NOTIFY_SPOOL_KEY_CHARS}"
  if existing="$(notify_spool__find "$key")"; then
    notify_spool__merge "$existing" "$word" "$maybe"
    return $?
  fi
  if [ "$(notify_spool_count)" -ge "$FYD_NOTIFY_SPOOL_MAX_FILES" ]; then
    notify_spool_bump_dropped 1
    return 1
  fi
  dir="$(notify_spool_dir)"
  queued_epoch="$(notify_spool_now_epoch)"
  final="$dir/$queued_epoch-$key.json"
  json="$(notify_spool__render "$priority" "$title" "$body" "$word" "$maybe" "$queued_epoch")" || return 1
  printf '%s\n' "$json" | notify_spool__write_atomic "$final"
}

# --- moving an item aside, recording a failure

# notify_spool__move_aside <path> <sub dir name> — to rejected/ or corrupt/ (never deleted); rc 1 when it cannot.
notify_spool__move_aside() {
  local target
  target="$(notify_spool_dir)/$2"
  # the sub dir gets the spool's umask too, so the other writer of the spool can use it (a root umask of 022 would lock it out)
  (umask "$(notify_spool_umask_value)" && mkdir -p "$target") 2>/dev/null || return 1
  mv -f "$1" "$target/${1##*/}"
}

# notify_spool__record_failure <path> <word> — attempts up, last_failure = word, maybe_delivered true if the word is ambiguous.
notify_spool__record_failure() {
  local maybe=false json
  if notify_put_is_ambiguous "$2"; then maybe=true; fi
  json="$(NOTIFY_SPOOL_ENV_WORD="$2" NOTIFY_SPOOL_ENV_MAYBE="$maybe" \
    jq '.attempts += 1 | .last_failure = env.NOTIFY_SPOOL_ENV_WORD | .maybe_delivered = (.maybe_delivered or (env.NOTIFY_SPOOL_ENV_MAYBE == "true"))' "$1" 2>/dev/null)" || return 1
  printf '%s\n' "$json" | notify_spool__write_atomic "$1"
}

# --- the lock of a flush (a dir made by mkdir; flock is not on the test Mac)

# notify_spool_take_lock — 0 when this process holds the lock. A lock older than the stale limit is a leftover: removed and retaken.
notify_spool_take_lock() {
  local lock modified now
  lock="$(notify_spool_dir)/$FYD_NOTIFY_FLUSH_LOCK_NAME"
  if mkdir "$lock" 2>/dev/null; then return 0; fi
  modified="$(stat -c %Y "$lock" 2>/dev/null || stat -f %m "$lock" 2>/dev/null)" || return 1
  [[ "$modified" =~ ^[0-9]+$ ]] || return 1
  now="$(notify_spool_now_epoch)"
  [ "$((now - modified))" -gt "$FYD_NOTIFY_FLUSH_LOCK_STALE_SECONDS" ] || return 1
  rmdir "$lock" 2>/dev/null || return 1
  mkdir "$lock" 2>/dev/null
}

# notify_spool_release_lock — gives the lock back.
notify_spool_release_lock() {
  rmdir "$(notify_spool_dir)/$FYD_NOTIFY_FLUSH_LOCK_NAME" 2>/dev/null || true
  return 0
}

# --- age limit

# notify_spool_drop_expired — removes every item older than the age limit; each adds to dropped_count and writes
# "dropped expired <title>" (the one line that carries a title; never the body).
notify_spool_drop_expired() {
  local path name now epoch title limit="$((FYD_NOTIFY_SPOOL_MAX_AGE_DAYS * NOTIFY_SPOOL_SECONDS_PER_DAY))"
  notify_spool_is_usable || return 0
  now="$(notify_spool_now_epoch)"
  while IFS= read -r path <&3; do
    name="${path##*/}"
    epoch="$(notify_spool_item_epoch "$path" queued_at_utc)" || epoch="${name%%-*}"
    [ "$((now - epoch))" -gt "$limit" ] || continue
    title="$(notify_spool_item_field "$path" title | tr -s '[:cntrl:]' ' ')"
    notify_log_line dropped expired "${title:--}"
    rm -f "$path" && notify_spool_bump_dropped 1
  done 3< <(notify_spool_list)
  return 0
}

# --- sending again

# notify_spool__last_line <text> — the last line of the text (the word a sender prints), kept only when it is a plain word.
notify_spool__last_line() {
  local word="${1##*$'\n'}"
  [[ "$word" =~ $NOTIFY_SPOOL_WORD_PATTERN ]] || word="$NOTIFY_SPOOL_UNKNOWN_WORD"
  printf '%s' "$word"
}

# notify_spool__flush_one <path> <sender> — handles one item; rc 0 = go on to the next, rc 1 = stop here.
# sent: removed and counted. Broken file: corrupt/. A failure that depends on this item (400, 413): rejected/, go on.
# Any other failure (it hits every item): the failure is written into the item and the flush stops.
notify_spool__flush_one() {
  local path="$1" sender="$2" out word
  if ! notify_spool_item_is_valid "$path"; then
    notify_spool__move_aside "$path" "$NOTIFY_SPOOL_CORRUPT_DIR_NAME" && notify_log_line dropped corrupt
    return 0
  fi
  if out="$("$sender" "$path")"; then
    rm -f "$path" || { notify_log_line lost spool_unlink; return 1; }
    NOTIFY_SPOOL_FLUSHED=$((NOTIFY_SPOOL_FLUSHED + 1))
    notify_log_line flushed "$FYD_NOTIFY_SUCCESS_HTTP_CODE"
    return 0
  fi
  word="$(notify_spool__last_line "$out")"
  if notify_put_is_item_specific "$word"; then
    notify_spool__move_aside "$path" "$NOTIFY_SPOOL_REJECTED_DIR_NAME" && notify_log_line dropped "rejected_$word"
    return 0
  fi
  notify_spool__record_failure "$path" "$word"
  notify_log_line spooled "$word"
  return 1
}

# notify_spool__flush_locked <max> <sender> — the loop of a flush (the lock is held by the caller); sets NOTIFY_SPOOL_FLUSHED.
notify_spool__flush_locked() {
  local path
  NOTIFY_SPOOL_FLUSHED=0
  # the list comes in on fd 3: the sender and the tools it runs must not be able to read it from stdin
  while IFS= read -r path <&3; do
    [ "$NOTIFY_SPOOL_FLUSHED" -lt "$1" ] || break
    notify_spool__flush_one "$path" "$2" || break
  done 3< <(notify_spool_list)
}

# notify_spool_flush <max> <sender function> — the one entry for sending again (the resend after a 204 and the cron, spec 5.4):
# drops the items older than the age limit, then sends waiting items oldest first, at most <max> sent; prints how many were sent.
# <sender function> is called with the item's path; it prints the failure word as its last line; rc 0 only for a 204.
# A lock that cannot be taken is not an error: it prints 0 and does nothing (the other flush is at work).
notify_spool_flush() {
  if ! notify_spool_is_usable || ! command -v jq >/dev/null 2>&1 || ! notify_spool_take_lock; then
    echo 0
    return 0
  fi
  notify_spool_drop_expired
  notify_spool__flush_locked "$1" "$2"
  notify_spool_release_lock
  echo "$NOTIFY_SPOOL_FLUSHED"
  return 0
}
