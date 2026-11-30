# shellcheck shell=bash
# scripts/lib/notify-put.sh — reads the token and URL (permissions checked) and sends one notice to ops by one put.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. No broadcast, no AI call; one HTTPS POST at most per call.
#
# Sourced, never executed; it does not change shell options (no `set`).
# Spec: docs/superpowers/specs/2026-11-30-notify-single-route-design.md 5.2, 6.2, 6.7 (join 2), 7.
# The token and URL are read from two files, kept in plain (not exported) variables, and handed to curl
# through `-K` (a config read from a pipe): never in argv, environment, log or spool file.
# This file knows nothing about the spool; it answers one put with one word (spec 7): "" success is rc 0.
#
# Where to connect: notify-send.sh calls notify_put_build_json and notify_put_send_once and reads the word.
# How to remove: delete this file with the route (spec 8).

NOTIFY_PUT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/notify-config.sh
. "$NOTIFY_PUT_LIB_DIR/notify-config.sh"
# shellcheck source=scripts/lib/notify-text.sh
. "$NOTIFY_PUT_LIB_DIR/notify-text.sh"

# set by notify_put_load_conf (plain variables, never exported)
NOTIFY_PUT_URL=''
NOTIFY_PUT_TOKEN=''
# set by notify_put_read_value
NOTIFY_PUT_VALUE=''

# notify_put_owner_group <path> — prints "<uid> <gid>" (numbers); rc 1 and no output when unreadable.
notify_put_owner_group() {
  local out
  out="$(stat -c '%u %g' "${1:-}" 2>/dev/null)" || out="$(stat -f '%u %g' "${1:-}" 2>/dev/null)" || return 1
  [[ "$out" =~ ^[0-9]+\ [0-9]+$ ]] || return 1
  printf '%s' "$out"
}

# notify_put_perms_ok <path> [<required gid>] — 0 only when ALL hold: owner uid 0; no other read/write; no group write;
# and, when a gid is given, the path's gid equals it. Any stat/find failure = not ok.
notify_put_perms_ok() {
  local ug uid gid found
  ug="$(notify_put_owner_group "$1")" || return 1
  uid="${ug% *}"
  gid="${ug#* }"
  [ "$uid" = 0 ] || return 1
  # find runs from / in a subshell: GNU find fails when the caller's cwd is unreadable (e.g. /root under runuser)
  found="$(cd / && find "$1" -prune \( -perm -0004 -o -perm -0002 -o -perm -0020 \) -print 2>/dev/null)" || return 1
  [ -z "$found" ] || return 1
  if [ "$#" -ge 2 ]; then [ "$gid" = "$2" ] || return 1; fi
  return 0
}

# notify_put_read_value <file> — NOTIFY_PUT_VALUE = content minus exactly one trailing newline.
# rc 1 unreadable, 2 empty, 3 NUL/odd bytes.
notify_put_read_value() {
  local raw size
  { [ -f "$1" ] && [ -r "$1" ]; } || return 1
  # braces + 2>/dev/null: bash 5 warns on stderr about a NUL byte here
  { raw="$(cat "$1"; printf x)"; } 2>/dev/null || return 1
  raw="${raw%x}"
  [ -n "$raw" ] || return 2
  size="$(LC_ALL=C wc -c < "$1")" || return 1
  [ "$((size + 0))" -eq "${#raw}" ] || return 3
  NOTIFY_PUT_VALUE="${raw%$'\n'}"
  return 0
}

# notify_put_read_conf_file <path> <dir gid> <pattern> <missing word> <bad word> — NOTIFY_PUT_VALUE, or the word on stdout and rc 1.
# Order: exists -> permissions -> read -> shape (a loosely protected secret is never read).
notify_put_read_conf_file() {
  local path="$1" dir_gid="$2" pattern="$3" missing_word="$4" bad_word="$5" read_rc
  { [ -f "$path" ] && [ -r "$path" ]; } || { printf '%s' "$missing_word"; return 1; }
  notify_put_perms_ok "$path" "$dir_gid" || { printf 'bad_conf_perms'; return 1; }
  notify_put_read_value "$path"
  read_rc=$?
  case "$read_rc" in
    0) ;;
    1|2) printf '%s' "$missing_word"; return 1 ;;
    *) printf '%s' "$bad_word"; return 1 ;;
  esac
  [[ "$NOTIFY_PUT_VALUE" =~ $pattern ]] || { printf '%s' "$bad_word"; return 1; }
  return 0
}

# notify_put_load_conf — sets NOTIFY_PUT_TOKEN and NOTIFY_PUT_URL and returns 0; else prints one word and returns 1.
# Words: no_token no_url bad_token bad_url bad_conf_perms. The dir is ${FYD_NOTIFY_CONF_DIR:-default}; a dir that is not
# there or not readable is no_token. Permissions: dir and files owned by uid 0, no other read/write, no group write,
# the files' group = the dir's group (spec 6.2).
notify_put_load_conf() {
  local conf_dir="${FYD_NOTIFY_CONF_DIR:-$FYD_NOTIFY_CONF_DIR_DEFAULT}" ug dir_gid
  NOTIFY_PUT_URL=''
  NOTIFY_PUT_TOKEN=''
  { [ -d "$conf_dir" ] && [ -r "$conf_dir" ] && [ -x "$conf_dir" ]; } || { printf 'no_token'; return 1; }
  notify_put_perms_ok "$conf_dir" || { printf 'bad_conf_perms'; return 1; }
  ug="$(notify_put_owner_group "$conf_dir")" || { printf 'bad_conf_perms'; return 1; }
  dir_gid="${ug#* }"
  # called directly (not in $(...)) so the value survives; the word, if any, is already on stdout
  notify_put_read_conf_file "$conf_dir/$FYD_NOTIFY_TOKEN_FILE_NAME" "$dir_gid" "$FYD_NOTIFY_TOKEN_PATTERN" no_token bad_token || return 1
  NOTIFY_PUT_TOKEN="$NOTIFY_PUT_VALUE"
  if ! notify_put_read_conf_file "$conf_dir/$FYD_NOTIFY_URL_FILE_NAME" "$dir_gid" "$FYD_NOTIFY_URL_PATTERN" no_url bad_url; then
    NOTIFY_PUT_TOKEN=
    return 1
  fi
  NOTIFY_PUT_URL="$NOTIFY_PUT_VALUE"
  return 0
}

# notify_put_json_field <json> <key> — that field as exact text (prints it followed by x, so a trailing newline survives $(...)).
notify_put_json_field() {
  printf '%s' "$1" | jq -j --arg k "$2" '.[$k]' && printf x
}

# notify_put_build_json <title> <body> — {project,title,body} as one JSON line (stdout, no newline); rc 1 unless the
# title and body read back exactly as given (odd bytes that jq would silently replace fail here).
notify_put_build_json() {
  local json back
  json="$(notify_text_json_object "${1:-}" "${2:-}")" || return 1
  back="$(notify_put_json_field "$json" title)" || return 1
  [ "${back%x}" = "${1:-}" ] || return 1
  back="$(notify_put_json_field "$json" body)" || return 1
  [ "${back%x}" = "${2:-}" ] || return 1
  printf '%s' "$json"
}

# notify_put_write_curl_config <url> <token> — the curl -K config; printf is a builtin so nothing reaches argv.
notify_put_write_curl_config() {
  printf 'url = "%s"\n' "$1"
  printf 'header = "Authorization: Bearer %s"\n' "$2"
  printf 'header = "X-Ops-Token: %s"\n' "$2"
  printf 'header = "Content-Type: application/json"\n'
}

# notify_put_send_once <json> — one put; prints one word (spec 7) and returns 0 only for the success code (no word then).
# Words: http_<3 digits> curl_<number> no_curl no_jq, and the words of notify_put_load_conf. The token and URL are read
# here, on every call (nothing is cached between calls).
notify_put_send_once() {
  local json="${1-}" http_code curl_rc
  notify_put_load_conf || return 1
  command -v curl >/dev/null 2>&1 || { printf 'no_curl'; return 1; }
  command -v jq >/dev/null 2>&1 || { printf 'no_jq'; return 1; }
  http_code="$(printf '%s' "$json" | curl -q -K <(notify_put_write_curl_config "$NOTIFY_PUT_URL" "$NOTIFY_PUT_TOKEN") -sS -o /dev/null -w '%{http_code}' --max-time "$FYD_NOTIFY_PUT_TIMEOUT_SECONDS" --data-binary @- 2>/dev/null)"
  curl_rc=$?
  if [ "$curl_rc" -ne 0 ]; then printf 'curl_%s' "$curl_rc"; return 1; fi
  if [ "$http_code" = "$FYD_NOTIFY_SUCCESS_HTTP_CODE" ]; then return 0; fi
  if [[ "$http_code" =~ ^[1-9][0-9]{2}$ ]]; then printf 'http_%s' "$http_code"; return 1; fi
  printf 'curl_%s' "$curl_rc"
  return 1
}

# notify_put_is_ambiguous <word> — 0 = "maybe delivered" (a resend may duplicate); 1 only for a word KNOWN not to have
# been placed (FYD_NOTIFY_NOT_PLACED_WORDS). Anything else, an unknown word included, is ambiguous (spec 7, org 5.3).
notify_put_is_ambiguous() {
  case " $FYD_NOTIFY_NOT_PLACED_WORDS " in
    *" ${1:-} "*) [ -n "${1:-}" ] && return 1 ;;
  esac
  return 0
}

# notify_put_is_item_specific <word> — 0 = the answer depends on that one item's content (http_400, http_413).
notify_put_is_item_specific() {
  case " $FYD_NOTIFY_ITEM_SPECIFIC_WORDS " in
    *" ${1:-} "*) [ -n "${1:-}" ] && return 0 ;;
  esac
  return 1
}
