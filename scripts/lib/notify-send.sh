# shellcheck shell=bash
# scripts/lib/notify-send.sh — sends one notice: compose -> count the backlog -> one put -> keep it in the spool if it did not end in a 204 -> send waiting ones again.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. One HTTPS put at most per notice (plus the waiting ones after a 204); no broadcast, no AI call.
#
# Sourced, never executed; it does not change shell options (no `set`).
# Spec: docs/superpowers/specs/2026-11-30-notify-single-route-design.md 5.2, 5.3, 5.5 (4), 6.7, 7.
# notify_send never asks whether the run is live: that is fyd_notify's one decision (scripts/lib/side-effects.sh).
# This file does not know the form of a spool file; it calls the notify_spool_* functions. It does not know the net;
# it calls notify_put_*. The text of the spool is the notice as the caller gave it (no [Uptime] footer, no backlog line):
# those are put on at the moment of every send, so a resent notice carries today's footer and is measured whole.
#
# Where to connect: scripts/lib/side-effects.sh (fyd_notify -> notify_send) and notify_spool_flush (notify_send_spooled_file).
# How to remove: delete this file with the route (spec 8).

NOTIFY_SEND_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/notify-config.sh
. "$NOTIFY_SEND_LIB_DIR/notify-config.sh"
# shellcheck source=scripts/lib/notify-text.sh
. "$NOTIFY_SEND_LIB_DIR/notify-text.sh"
# shellcheck source=scripts/lib/notify-put.sh
. "$NOTIFY_SEND_LIB_DIR/notify-put.sh"
# shellcheck source=scripts/lib/notify-spool.sh
. "$NOTIFY_SEND_LIB_DIR/notify-spool.sh"

# the checkout (or watcher home) that holds public/api/validator.json for the [Uptime] footer: two levels above this lib
NOTIFY_SEND_REPO_ROOT="$(cd "$NOTIFY_SEND_LIB_DIR/../.." && pwd)"

# notify_send_try_put <priority> <title> <body> <line before> <line after> — composes the notice and puts it once.
# stdout: the failure word (nothing on success); rc 0 only for a 204. A text that cannot be made to fit is `too_long`,
# one that cannot be written as JSON is `bad_text`.
notify_send_try_put() {
  local json
  notify_text_compose "$1" "$2" "$3" "$4" "$5" "$NOTIFY_SEND_REPO_ROOT" || { printf 'too_long'; return 1; }
  json="$(notify_put_build_json "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_BODY")" || { printf 'bad_text'; return 1; }
  notify_put_send_once "$json"
}

# notify_send_keep <priority> <title> <body> <word> — puts the notice in the spool. rc 0 kept; rc 2 lost (and the log line says why).
notify_send_keep() {
  if notify_spool_store "$1" "$2" "$3" "$4"; then
    notify_log_line spooled "$4"
    return 0
  fi
  if notify_spool_is_usable && [ "$(notify_spool_count)" -ge "$FYD_NOTIFY_SPOOL_MAX_FILES" ]; then
    notify_log_line lost spool_full
  else
    notify_log_line lost no_spool_dir
  fi
  return 2
}

# notify_send <priority> <title> <body> — rc 0: a 204, or the notice is kept in the spool; rc 2: it could not even be kept.
# The caller (fyd_notify) has checked the three arguments and that the run is live.
notify_send() {
  local priority title="$2" body="$3" note word
  priority="$(notify_text_normalize_priority "$1")"
  if [ "$priority" != "$1" ]; then notify_log_line put priority_defaulted; fi
  note="$(notify_text_backlog_note "$(notify_spool_count)" "$(notify_spool_oldest_epoch)" "$(notify_spool_dropped_count)" "$(notify_spool_aside_count)")"
  if word="$(notify_send_try_put "$priority" "$title" "$body" '' "$note")"; then
    notify_log_line put "$FYD_NOTIFY_SUCCESS_HTTP_CODE"
    if [ "$(notify_spool_dropped_count)" -ge 1 ]; then notify_spool_reset_dropped; fi
    notify_spool_flush "$FYD_NOTIFY_INLINE_FLUSH_MAX" notify_send_spooled_file >/dev/null
    return 0
  fi
  notify_send_keep "$priority" "$title" "$body" "$word"
}

# notify_send_spooled_file <path> — sends one waiting item (the sender notify_spool_flush is given). The late line says when
# it was first meant to go, how often it came, and whether an earlier try may have been delivered. stdout: the failure word
# on the last line; rc 0 only for a 204.
notify_send_spooled_file() {
  local path="$1" priority title body late word
  command -v jq >/dev/null 2>&1 || { echo no_jq; return 1; }
  priority="$(notify_spool_item_field "$path" priority)"
  title="$(notify_spool_item_field "$path" title; printf x)"
  body="$(notify_spool_item_field "$path" body; printf x)"
  late="$(notify_text_late_line "$(notify_spool_item_epoch "$path" queued_at_utc)" "$(notify_spool_item_field "$path" repeat_count)" \
    "$(notify_spool_item_epoch "$path" last_at_utc)" "$(notify_spool_item_field "$path" maybe_delivered)")"
  if word="$(notify_send_try_put "$priority" "${title%x}" "${body%x}" "$late" '')"; then
    return 0
  fi
  printf '%s\n' "$word"
  return 1
}
