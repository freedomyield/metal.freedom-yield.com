# shellcheck shell=bash
# scripts/lib/notify-text.sh — builds the sentence of one notice: title, body, [Uptime] footer, backlog and late lines,
# and the length fit (2000 chars, 8192 JSON bytes). No network, no file written, no AI call.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads the validator json (read-only) and nothing else.
#
# Sourced, never executed; it does not change shell options (no `set`).
# Spec: docs/superpowers/specs/2026-11-30-notify-single-route-design.md 5.3, 5.5 (4), 6.2, 7.
# Values (limits, names, zone) come from notify-config.sh; only the Japanese sentence shapes live here.
# Lengths are counted in code points by jq (never by bash, whose answer depends on the locale).
# The text goes to jq by environment variables, never by argv, so it is not visible in a process list.
#
# Where to connect: notify-put.sh (JSON object) and notify-send.sh (compose) source this file.
# How to remove: delete this file with the route (spec 8).

NOTIFY_TEXT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/notify-config.sh
. "$NOTIFY_TEXT_LIB_DIR/notify-config.sh"

# --- sentence shapes (printf formats)
NOTIFY_TEXT_BACKLOG_FORMAT='（送れずに溜まっている知らせ %s 件・最も古いもの %s JST。続けて送り直します）'
NOTIFY_TEXT_DROPPED_FORMAT='（溜めが一杯か古すぎて捨てた知らせ %s 件）'
NOTIFY_TEXT_ASIDE_FORMAT='（送れずに脇へ移した知らせ %s 件。notify-report.sh で見られます）'
NOTIFY_TEXT_LATE_FORMAT='（遅れ: 元は %s JST'
NOTIFY_TEXT_LATE_REPEAT_FORMAT='・同じ知らせ %s 回・最後 %s'
NOTIFY_TEXT_LATE_MAYBE_DUPLICATE='・重複の恐れ'
NOTIFY_TEXT_UNKNOWN_TIME='不明'
NOTIFY_TEXT_TRUNCATED_FORMAT='…（長すぎるため切りました・元は %s 字）'

# parts of the composed body, kept so notify_text_fit_limits can shrink only the original body
NOTIFY_TEXT_PART_HEAD=''
NOTIFY_TEXT_PART_MAIN=''
NOTIFY_TEXT_PART_TAIL=''

# notify_text_normalize_priority <p> — one of urgent|high|default|low|min, else default.
notify_text_normalize_priority() {
  case "${1:-}" in
    urgent|high|default|low|min) printf '%s' "$1" ;;
    *) printf 'default' ;;
  esac
}

# notify_text_priority_word <p> — the Japanese word of the normalized priority.
notify_text_priority_word() {
  local priority pair
  priority="$(notify_text_normalize_priority "${1:-}")"
  for pair in $FYD_NOTIFY_PRIORITY_WORDS; do
    if [ "${pair%%=*}" = "$priority" ]; then
      printf '%s' "${pair#*=}"
      return 0
    fi
  done
  return 1
}

# notify_text_is_blank <text> — 0 when empty or only white space.
notify_text_is_blank() {
  [[ "${1:-}" =~ ^[[:space:]]*$ ]]
}

# notify_text_build_title <p> <title> — "【word】title"; an empty or blank title becomes the default title.
notify_text_build_title() {
  local title="${2:-}"
  if notify_text_is_blank "$title"; then title="$FYD_NOTIFY_TITLE_DEFAULT"; fi
  printf '【%s】%s' "$(notify_text_priority_word "${1:-}")" "$title"
}

# notify_text_build_body <title> <body> — the body as is; an empty or blank body becomes the title (a blank title: the default).
notify_text_build_body() {
  local title="${1:-}" body="${2:-}"
  if notify_text_is_blank "$body"; then
    if notify_text_is_blank "$title"; then body="$FYD_NOTIFY_TITLE_DEFAULT"; else body="$title"; fi
  fi
  printf '%s' "$body"
}

# notify_text_uptime_footer <repo_root> — "[Uptime] N%" or nothing (.uptime.network of the validator json).
notify_text_uptime_footer() {
  local json_path="${1:-}/${FYD_NOTIFY_VALIDATOR_JSON_REL}" uptime_value
  [ -r "$json_path" ] || return 0
  uptime_value="$(jq -r '.uptime.network // empty' "$json_path" 2>/dev/null)" || return 0
  if [ -n "$uptime_value" ]; then
    printf '[Uptime] %s%%' "$uptime_value"
  fi
  return 0
}

# notify_text_format_jst <epoch> — "YYYY-MM-DD HH:MM" in FYD_NOTIFY_DISPLAY_TZ (GNU date -d, else BSD date -r).
notify_text_format_jst() {
  local epoch="${1:-}"
  [[ "$epoch" =~ ^[0-9]+$ ]] || return 1
  TZ="$FYD_NOTIFY_DISPLAY_TZ" date -d "@$epoch" '+%Y-%m-%d %H:%M' 2>/dev/null \
    || TZ="$FYD_NOTIFY_DISPLAY_TZ" date -r "$epoch" '+%Y-%m-%d %H:%M' 2>/dev/null
}

# notify_text_format_or_unknown <epoch> — format_jst, or the unknown word when the epoch is not a number.
notify_text_format_or_unknown() {
  notify_text_format_jst "$1" || printf '%s' "$NOTIFY_TEXT_UNKNOWN_TIME"
}

# notify_text_backlog_note <count> <oldest epoch> <dropped count> <aside count> — the note(s) added to the next notice that gets through.
# The backlog line when count >= 1, the dropped line when dropped >= 1, the aside line (rejected/ + corrupt/) when aside >= 1,
# in that order, joined by one newline; nothing when all are 0.
notify_text_backlog_note() {
  local count="${1:-0}" oldest="${2:-}" dropped="${3:-0}" aside="${4:-0}" note=''
  [[ "$count" =~ ^[0-9]+$ ]] || count=0
  [[ "$dropped" =~ ^[0-9]+$ ]] || dropped=0
  [[ "$aside" =~ ^[0-9]+$ ]] || aside=0
  if [ "$count" -ge 1 ]; then
    # shellcheck disable=SC2059  # the format is one of the constants above
    printf -v note "$NOTIFY_TEXT_BACKLOG_FORMAT" "$count" "$(notify_text_format_or_unknown "$oldest")"
  fi
  if [ "$dropped" -ge 1 ]; then
    [ -z "$note" ] || note="$note"$'\n'
    # shellcheck disable=SC2059
    printf -v note "%s$NOTIFY_TEXT_DROPPED_FORMAT" "$note" "$dropped"
  fi
  if [ "$aside" -ge 1 ]; then
    [ -z "$note" ] || note="$note"$'\n'
    # shellcheck disable=SC2059
    printf -v note "%s$NOTIFY_TEXT_ASIDE_FORMAT" "$note" "$aside"
  fi
  printf '%s' "$note"
}

# notify_text_late_line <queued epoch> <repeat_count> <last epoch> <maybe_delivered true|false> — the first line of a resent notice.
notify_text_late_line() {
  local queued="${1:-}" repeat="${2:-1}" last="${3:-}" maybe="${4:-false}" line last_time
  [[ "$repeat" =~ ^[0-9]+$ ]] || repeat=1
  # shellcheck disable=SC2059
  printf -v line "$NOTIFY_TEXT_LATE_FORMAT" "$(notify_text_format_or_unknown "$queued")"
  if [ "$repeat" -ge 2 ]; then
    last_time="$(notify_text_format_or_unknown "$last")"
    # shellcheck disable=SC2059
    printf -v line "%s$NOTIFY_TEXT_LATE_REPEAT_FORMAT" "$line" "$repeat" "${last_time#* }"
  fi
  if [ "$maybe" = true ]; then line="$line$NOTIFY_TEXT_LATE_MAYBE_DUPLICATE"; fi
  printf '%s）' "$line"
}

# notify_text_json_object <title> <body> — {project,title,body} as one compact JSON line without a newline (the shape put sends).
notify_text_json_object() {
  NOTIFY_TEXT_ENV_PROJECT="$FYD_NOTIFY_PROJECT" NOTIFY_TEXT_ENV_TITLE="${1:-}" NOTIFY_TEXT_ENV_BODY="${2:-}" \
    jq -njc '{project: env.NOTIFY_TEXT_ENV_PROJECT, title: env.NOTIFY_TEXT_ENV_TITLE, body: env.NOTIFY_TEXT_ENV_BODY}'
}

# notify_text_body_fits <title> <body> — 0 when "【project】title\nbody" is within the char limit and the JSON within the byte limit.
# Any failure to measure (no jq, odd bytes) is "does not fit".
notify_text_body_fits() {
  local chars json bytes
  chars="$(NOTIFY_TEXT_ENV_PROJECT="$FYD_NOTIFY_PROJECT" NOTIFY_TEXT_ENV_TITLE="${1:-}" NOTIFY_TEXT_ENV_BODY="${2:-}" \
    jq -nr '("【" + env.NOTIFY_TEXT_ENV_PROJECT + "】" + env.NOTIFY_TEXT_ENV_TITLE + "\n" + env.NOTIFY_TEXT_ENV_BODY) | length')" || return 1
  [[ "$chars" =~ ^[0-9]+$ ]] || return 1
  json="$(notify_text_json_object "${1:-}" "${2:-}")" || return 1
  bytes="$(printf '%s' "$json" | LC_ALL=C wc -c)" || return 1
  bytes="$((bytes + 0))"
  [ "$chars" -le "$FYD_NOTIFY_TEXT_MAX_CHARS" ] && [ "$bytes" -le "$FYD_NOTIFY_PUT_MAX_BYTES" ]
}

# notify_text_cut_main <chars> — the first <chars> code points of NOTIFY_TEXT_PART_MAIN, then the truncation mark (stdout, exact).
notify_text_cut_main() {
  local kept
  kept="$(printf '%s' "$NOTIFY_TEXT_PART_MAIN" | jq -Rsj --argjson n "$1" '.[0:$n]' && printf x)" || return 1
  printf '%s%s' "${kept%x}" "$NOTIFY_TEXT_MARK"
}

# notify_text_fit_limits — sets NOTIFY_TEXT_BODY so that "【project】TITLE\nBODY" is <= 2000 chars and the JSON <= 8192 bytes.
# Only the original body (the middle part) is shortened, with the truncation mark; the lines before and after and the footer stay.
# Binary search over the cut length (at most 16 measurements). Rc 0 fits (cut or not); 1 it cannot be made to fit.
notify_text_fit_limits() {
  local main_chars lo hi mid best=-1 steps=0 candidate
  main_chars="$(printf '%s' "$NOTIFY_TEXT_PART_MAIN" | jq -Rs 'length')" || return 1
  [[ "$main_chars" =~ ^[0-9]+$ ]] || return 1
  if [ "$main_chars" -le "$FYD_NOTIFY_TEXT_MAX_CHARS" ] \
    && notify_text_body_fits "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_PART_HEAD$NOTIFY_TEXT_PART_MAIN$NOTIFY_TEXT_PART_TAIL"; then
    NOTIFY_TEXT_BODY="$NOTIFY_TEXT_PART_HEAD$NOTIFY_TEXT_PART_MAIN$NOTIFY_TEXT_PART_TAIL"
    return 0
  fi
  # shellcheck disable=SC2059
  printf -v NOTIFY_TEXT_MARK "$NOTIFY_TEXT_TRUNCATED_FORMAT" "$main_chars"
  lo=0
  hi="$main_chars"
  [ "$hi" -le "$FYD_NOTIFY_TEXT_MAX_CHARS" ] || hi="$FYD_NOTIFY_TEXT_MAX_CHARS"
  while [ "$lo" -le "$hi" ] && [ "$steps" -lt 16 ]; do
    steps=$((steps + 1))
    mid=$(((lo + hi) / 2))
    candidate="$(notify_text_cut_main "$mid" && printf x)" || return 1
    candidate="$NOTIFY_TEXT_PART_HEAD${candidate%x}$NOTIFY_TEXT_PART_TAIL"
    if notify_text_body_fits "$NOTIFY_TEXT_TITLE" "$candidate"; then
      best="$mid"
      lo=$((mid + 1))
    else
      hi=$((mid - 1))
    fi
  done
  [ "$best" -ge 0 ] || return 1
  candidate="$(notify_text_cut_main "$best" && printf x)" || return 1
  NOTIFY_TEXT_BODY="$NOTIFY_TEXT_PART_HEAD${candidate%x}$NOTIFY_TEXT_PART_TAIL"
  return 0
}

# notify_text_compose <p> <title> <body> <line before> <line after> <repo_root>
# Sets NOTIFY_TEXT_TITLE ("【word】title") and NOTIFY_TEXT_BODY ("[before\n]body[\nafter][\n\nfooter]", cut to fit).
# Variables, not stdout: $(...) would drop a trailing newline of the body. Rc 0, or 1 (too_long: cannot be made to fit).
notify_text_compose() {
  local priority="${1:-}" title="${2:-}" body="${3:-}" before="${4:-}" after="${5:-}" repo_root="${6:-}" main footer
  NOTIFY_TEXT_TITLE="$(notify_text_build_title "$priority" "$title")"
  main="$(notify_text_build_body "$title" "$body"; printf x)"
  footer="$(notify_text_uptime_footer "$repo_root")"
  NOTIFY_TEXT_PART_MAIN="${main%x}"
  NOTIFY_TEXT_PART_HEAD=''
  NOTIFY_TEXT_PART_TAIL=''
  if [ -n "$before" ]; then NOTIFY_TEXT_PART_HEAD="$before"$'\n'; fi
  if [ -n "$after" ]; then NOTIFY_TEXT_PART_TAIL=$'\n'"$after"; fi
  if [ -n "$footer" ]; then NOTIFY_TEXT_PART_TAIL="$NOTIFY_TEXT_PART_TAIL"$'\n\n'"$footer"; fi
  # shellcheck disable=SC2034  # read by notify-send.sh and the tests
  NOTIFY_TEXT_BODY=''
  notify_text_fit_limits
}
