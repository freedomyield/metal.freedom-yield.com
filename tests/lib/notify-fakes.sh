# shellcheck shell=bash
# tests/lib/notify-fakes.sh — shared fixture parts for every notify test (sourced, not executed).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Everything lives in one temp dir; the fake curl never touches a network.
#
# notify_fake_setup <parent dir> builds one fake host under a new temp dir and exports:
#   FYD_NOTIFY_CONF_DIR   token + url files (dir 750, files 640; a throw-away token, the URL is on the reserved .invalid TLD)
#   FYD_NOTIFY_SPOOL_DIR  an empty dir (700)
# and sets (plain, not exported):
#   NOTIFY_FAKE_PATH         fake curl/logger/stat dirs first, then the real PATH
#   NOTIFY_FAKE_PATH_NOCURL  a PATH with no curl and no real one behind it (fake stat, a few linked tools, jq)
#   NOTIFY_FAKE_PATH_NOJQ    a PATH with the fake curl and no jq
#   NOTIFY_FAKE_REC          what the fakes recorded (puts.jsonl argv.log config.log env.log logger.log)
#   NOTIFY_FAKE_TOKEN        the throw-away token (so a test can grep for it)
#
# Fake curl: appends the stdin body as one line to puts.jsonl, argv to argv.log, the -K file to config.log, its env to
# env.log. The answer number is the first line of $NOTIFY_FAKE_REC/codes (consumed one per call), else NOTIFY_FAKE_CODE
# (default 204). Its exit number is NOTIFY_FAKE_CURL_RC (default 0). Fake logger: appends its arguments to logger.log.
# Fake stat: a "%u %g" query for a path at or under FYD_NOTIFY_CONF_DIR answers owner uid 0 (a test user cannot chown);
# NOTIFY_FAKE_STAT_UID_REAL="dir token url" (any subset) passes the real uid for those; NOTIFY_FAKE_STAT_GID_DIR /
# _TOKEN / _URL override the group. Every other query goes to the real stat.

NOTIFY_FAKE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/notify-config.sh
. "$NOTIFY_FAKE_LIB_DIR/../../scripts/lib/notify-config.sh"

NOTIFY_FAKE_TOOL_NAMES='bash cat find wc dirname env tr stat date head tail sed mv rm mkdir ls sort cut'
NOTIFY_FAKE_URL='https://ops.example.invalid/notify-relay/put'

notify_fake_random_token() {
  LC_ALL=C tr -dc 'A-Za-z0-9_-' < /dev/urandom | head -c 43
}

notify_fake_link_tools() { # <dir> <with_jq 0|1>
  local tool_dir="$1" with_jq="$2" tool tool_path
  mkdir -p "$tool_dir"
  for tool in $NOTIFY_FAKE_TOOL_NAMES; do
    tool_path="$(command -v "$tool")" || continue
    ln -s "$tool_path" "$tool_dir/$tool"
  done
  if [ "$with_jq" = 1 ]; then ln -s "$(command -v jq)" "$tool_dir/jq"; fi
}

notify_fake_write_curl() {
  cat > "$NOTIFY_FAKE_BIN/curl" <<'FAKE'
#!/bin/bash
rec="$NOTIFY_FAKE_REC"
printf '%s\n' "$@" >> "$rec/argv.log"
printf -- '--\n' >> "$rec/argv.log"
prev=''
for arg in "$@"; do
  if [ "$prev" = "-K" ]; then cat "$arg" >> "$rec/config.log"; fi
  prev="$arg"
done
body="$(cat)"
printf '%s\n' "$body" >> "$rec/puts.jsonl"
env >> "$rec/env.log"
if [ -s "$rec/codes" ]; then
  code="$(head -n 1 "$rec/codes")"
  sed -e '1d' "$rec/codes" > "$rec/codes.next"
  mv "$rec/codes.next" "$rec/codes"
else
  code="${NOTIFY_FAKE_CODE-204}"
fi
printf '%s' "$code"
exit "${NOTIFY_FAKE_CURL_RC:-0}"
FAKE
  chmod +x "$NOTIFY_FAKE_BIN/curl"
}

notify_fake_write_logger() {
  cat > "$NOTIFY_FAKE_BIN/logger" <<'FAKE'
#!/bin/bash
printf '%s\n' "$*" >> "$NOTIFY_FAKE_REC/logger.log"
exit 0
FAKE
  chmod +x "$NOTIFY_FAKE_BIN/logger"
}

notify_fake_write_stat() {
  cat > "$NOTIFY_FAKE_STATBIN/stat" <<'FAKE'
#!/bin/bash
if [ "$#" -eq 3 ] && { [ "$1" = -c ] || [ "$1" = -f ]; } && [ "$2" = '%u %g' ]; then
  out="$("$NOTIFY_FAKE_REAL_STAT" "$@")" || exit $?
  uid="${out% *}"; gid="${out#* }"
  conf="${FYD_NOTIFY_CONF_DIR-}"
  if [ -n "$conf" ]; then
    case "$3" in
      "$conf"|"$conf"/*)
        if [ "$3" = "$conf" ]; then kind=dir
        elif [ "$3" = "$NOTIFY_FAKE_TOKEN_PATH" ]; then kind=token
        else kind=url; fi
        case "$kind" in
          dir) [ -z "${NOTIFY_FAKE_STAT_GID_DIR-}" ] || gid="$NOTIFY_FAKE_STAT_GID_DIR" ;;
          token) [ -z "${NOTIFY_FAKE_STAT_GID_TOKEN-}" ] || gid="$NOTIFY_FAKE_STAT_GID_TOKEN" ;;
          url) [ -z "${NOTIFY_FAKE_STAT_GID_URL-}" ] || gid="$NOTIFY_FAKE_STAT_GID_URL" ;;
        esac
        case " ${NOTIFY_FAKE_STAT_UID_REAL-} " in *" $kind "*) ;; *) uid=0 ;; esac ;;
    esac
  fi
  printf '%s %s' "$uid" "$gid"
  exit 0
fi
exec "$NOTIFY_FAKE_REAL_STAT" "$@"
FAKE
  chmod +x "$NOTIFY_FAKE_STATBIN/stat"
}

# notify_fake_write_conf — valid token and url files (also the reset after a broken case).
notify_fake_write_conf() {
  printf '%s\n' "$NOTIFY_FAKE_TOKEN" > "$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_TOKEN_FILE_NAME"
  printf '%s\n' "$NOTIFY_FAKE_URL" > "$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_URL_FILE_NAME"
  chmod "$FYD_NOTIFY_CONF_DIR_MODE" "$FYD_NOTIFY_CONF_DIR"
  chmod "$FYD_NOTIFY_CONF_FILE_MODE" "$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_TOKEN_FILE_NAME" "$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_URL_FILE_NAME"
}

# The temp dir is made by the one guard (tests/lib/tmpdir-guard.sh), never by a bare mktemp.
if [ "${TG_LOADED:-}" != 1 ]; then
  # shellcheck source=tests/lib/tmpdir-guard.sh
  . "$(dirname "${BASH_SOURCE[0]}")/tmpdir-guard.sh"
fi

# notify_fake_setup <parent dir>
notify_fake_setup() {
  local parent="$1"
  NOTIFY_FAKE_DIR="$(tg_make_tmpdir notify-fake "$parent")" || return 1
  NOTIFY_FAKE_BIN="$NOTIFY_FAKE_DIR/bin"
  NOTIFY_FAKE_STATBIN="$NOTIFY_FAKE_DIR/statbin"
  NOTIFY_FAKE_TOOLS="$NOTIFY_FAKE_DIR/tools"
  NOTIFY_FAKE_TOOLS_NOJQ="$NOTIFY_FAKE_DIR/tools-nojq"
  NOTIFY_FAKE_REC="$NOTIFY_FAKE_DIR/rec"
  FYD_NOTIFY_CONF_DIR="$NOTIFY_FAKE_DIR/conf"
  FYD_NOTIFY_SPOOL_DIR="$NOTIFY_FAKE_DIR/spool"
  mkdir -p "$NOTIFY_FAKE_BIN" "$NOTIFY_FAKE_STATBIN" "$NOTIFY_FAKE_REC" "$FYD_NOTIFY_CONF_DIR" "$FYD_NOTIFY_SPOOL_DIR"
  chmod 700 "$FYD_NOTIFY_SPOOL_DIR"
  NOTIFY_FAKE_TOKEN_PATH="$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_TOKEN_FILE_NAME"
  NOTIFY_FAKE_REAL_STAT="$(command -v stat)"
  NOTIFY_FAKE_STAT_UID_REAL=''; NOTIFY_FAKE_STAT_GID_DIR=''; NOTIFY_FAKE_STAT_GID_TOKEN=''; NOTIFY_FAKE_STAT_GID_URL=''
  NOTIFY_FAKE_CODE=204; NOTIFY_FAKE_CURL_RC=0
  export FYD_NOTIFY_CONF_DIR FYD_NOTIFY_SPOOL_DIR NOTIFY_FAKE_REC NOTIFY_FAKE_REAL_STAT NOTIFY_FAKE_TOKEN_PATH
  export NOTIFY_FAKE_STAT_UID_REAL NOTIFY_FAKE_STAT_GID_DIR NOTIFY_FAKE_STAT_GID_TOKEN NOTIFY_FAKE_STAT_GID_URL
  export NOTIFY_FAKE_CODE NOTIFY_FAKE_CURL_RC
  notify_fake_write_curl
  notify_fake_write_logger
  notify_fake_write_stat
  notify_fake_link_tools "$NOTIFY_FAKE_TOOLS" 1
  notify_fake_link_tools "$NOTIFY_FAKE_TOOLS_NOJQ" 0
  # shellcheck disable=SC2034  # read by the tests that source this file
  NOTIFY_FAKE_PATH="$NOTIFY_FAKE_BIN:$NOTIFY_FAKE_STATBIN:$PATH"
  # shellcheck disable=SC2034
  NOTIFY_FAKE_PATH_NOCURL="$NOTIFY_FAKE_STATBIN:$NOTIFY_FAKE_TOOLS"
  # shellcheck disable=SC2034
  NOTIFY_FAKE_PATH_NOJQ="$NOTIFY_FAKE_BIN:$NOTIFY_FAKE_STATBIN:$NOTIFY_FAKE_TOOLS_NOJQ"
  # shellcheck disable=SC2034
  NOTIFY_FAKE_TOKEN="$(notify_fake_random_token)"
  notify_fake_write_conf
}

# notify_fake_reset_rec — forget what the fakes recorded (and any queued answer numbers).
notify_fake_reset_rec() {
  rm -f "$NOTIFY_FAKE_REC"/*
}

# notify_fake_queue_codes <number>... — answer numbers for the next puts, one per call, in order.
notify_fake_queue_codes() {
  local code
  for code in "$@"; do printf '%s\n' "$code" >> "$NOTIFY_FAKE_REC/codes"; done
}

# notify_fake_put_count — how many puts the fake curl saw (lines of puts.jsonl).
notify_fake_put_count() {
  if [ -f "$NOTIFY_FAKE_REC/puts.jsonl" ]; then wc -l < "$NOTIFY_FAKE_REC/puts.jsonl" | tr -d ' '; else echo 0; fi
}

# notify_fake_put_field <n> <project|title|body> — that field of the n-th put (from 1), exactly as sent.
notify_fake_put_field() {
  local field
  field="$(sed -n "${1}p" "$NOTIFY_FAKE_REC/puts.jsonl" | jq -j --arg k "$2" '.[$k] // empty' && printf x)" || return 1
  printf '%s' "${field%x}"
}

# notify_fake_spool_count — spool files (the ones the route counts: <10 digits>-<16 hex>.json).
notify_fake_spool_count() {
  local count=0 path name
  for path in "$FYD_NOTIFY_SPOOL_DIR"/*; do
    [ -f "$path" ] || continue
    name="${path##*/}"
    if [[ "$name" =~ ^[0-9]{10}-[0-9a-f]{16}\.json$ ]]; then count=$((count + 1)); fi
  done
  echo "$count"
}

# notify_fake_cleanup — remove the fake host (re-opens a chmod 000 dir first).
notify_fake_cleanup() {
  [ -n "${NOTIFY_FAKE_DIR:-}" ] || return 0
  chmod -R u+rwx "$NOTIFY_FAKE_DIR" 2>/dev/null || true
  tg_remove_tmpdir "$NOTIFY_FAKE_DIR"
  NOTIFY_FAKE_DIR=''
}
