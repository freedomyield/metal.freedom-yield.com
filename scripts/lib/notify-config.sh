# shellcheck shell=bash
# scripts/lib/notify-config.sh — the definition table of the single notify route (names and values only).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. No function, no command, no network, no broadcast, no AI call.
#
# Sourced, never executed; it does not change shell options (no `set`).
# Source of truth: docs/superpowers/specs/2026-11-30-notify-single-route-design.md 6.2.
# Every other notify script uses these names; none repeats a value. The names are not readonly so
# tests can re-source the file. The only environment overrides in the whole route are the two places
# (FYD_NOTIFY_CONF_DIR, FYD_NOTIFY_SPOOL_DIR); nothing here reads them.
#
# Where to connect: scripts/lib/notify-{text,put,spool,send}.sh and the installers source this file.
# How to remove: delete this file together with the route (spec 8).

# --- places (the *_DEFAULT is the validator host; the web host and the tests override by env)
# shellcheck disable=SC2034  # every name below is read by the other notify scripts
FYD_NOTIFY_CONF_DIR_DEFAULT='/etc/freedom-yield/notify-relay'
FYD_NOTIFY_SPOOL_DIR_DEFAULT='/var/lib/freedom-yield/notify-spool'
FYD_NOTIFY_TOKEN_FILE_NAME='token'
FYD_NOTIFY_URL_FILE_NAME='url'

# --- shapes
FYD_NOTIFY_TOKEN_PATTERN='^[A-Za-z0-9_-]{43}$'
FYD_NOTIFY_URL_PATTERN='^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/notify-relay/put$'

# --- text
FYD_NOTIFY_PROJECT='Metal'
FYD_NOTIFY_TITLE_DEFAULT='Freedom Yield ops'
FYD_NOTIFY_PRIORITY_WORDS='urgent=緊急 high=高 default=通常 low=低 min=最低'
FYD_NOTIFY_TEXT_MAX_CHARS=2000
FYD_NOTIFY_PUT_MAX_BYTES=8192
FYD_NOTIFY_VALIDATOR_JSON_REL='public/api/validator.json'
FYD_NOTIFY_DISPLAY_TZ='Asia/Tokyo'

# --- put
FYD_NOTIFY_PUT_TIMEOUT_SECONDS=10
FYD_NOTIFY_SUCCESS_HTTP_CODE=204

# --- how a failure word is read (spec 7): only these words are KNOWN not to have been placed; any other word is "maybe delivered"
FYD_NOTIFY_NOT_PLACED_WORDS='http_400 http_401 http_404 http_405 http_413 http_503 http_507 curl_6 curl_7 curl_35 curl_60 no_curl no_jq bad_text too_long no_token no_url bad_token bad_url bad_conf_perms'
# the words that depend on the one item sent (resending the same item gets the same answer): a flush moves it aside and goes on
FYD_NOTIFY_ITEM_SPECIFIC_WORDS='http_400 http_413'

# --- spool and flush
FYD_NOTIFY_SPOOL_MAX_FILES=500
FYD_NOTIFY_SPOOL_MAX_AGE_DAYS=14
FYD_NOTIFY_INLINE_FLUSH_MAX=5
FYD_NOTIFY_CRON_FLUSH_MAX=50
FYD_NOTIFY_FLUSH_LOCK_NAME='.flush.lock'
FYD_NOTIFY_FLUSH_LOCK_STALE_SECONDS=600
FYD_NOTIFY_DROPPED_FILE_NAME='dropped_count'
FYD_NOTIFY_SPOOL_SCHEMA='metal.notify.spool'

# --- log and cron
FYD_NOTIFY_LOG_TAG='metal-notify'
FYD_NOTIFY_FLUSH_CRON_FILE='metal-notify-flush'
FYD_NOTIFY_FLUSH_CRON_SCHEDULE='*/15 * * * *'

# --- modes (the conf dir and files are owned by uid 0; the group is read from the host by the installer)
FYD_NOTIFY_CONF_DIR_MODE=750
FYD_NOTIFY_CONF_FILE_MODE=640
# Two hosts, two values (supervisor ruling): validator host = root and the sender group both write
# (setgid dir); web host = the watcher's owner only.
FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST=2770
FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST=700
FYD_NOTIFY_SPOOL_FILE_UMASK_VALIDATOR_HOST=007
FYD_NOTIFY_SPOOL_FILE_UMASK_WEB_HOST=077
