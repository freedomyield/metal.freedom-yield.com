#!/usr/bin/env bash
# tests/notify-lib/test-notify-config.sh — scripts/lib/notify-config.sh holds exactly the spec 6.2 names and values.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads one file; no network.
# NOTIFY_CONFIG_UNDER_TEST=<path> tries another copy (the mutation net uses it).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONFIG_UNDER_TEST="${NOTIFY_CONFIG_UNDER_TEST:-$REPO_ROOT/scripts/lib/notify-config.sh}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"

# name<TAB>value — the pin (spec 6.2, the names the supervisor added: split host modes and validator json path, and the two failure-word lists of spec 7)
EXPECTED="$(cat <<'TABLE'
FYD_NOTIFY_CONF_DIR_DEFAULT	/etc/freedom-yield/notify-relay
FYD_NOTIFY_SPOOL_DIR_DEFAULT	/var/lib/freedom-yield/notify-spool
FYD_NOTIFY_TOKEN_FILE_NAME	token
FYD_NOTIFY_URL_FILE_NAME	url
FYD_NOTIFY_TOKEN_PATTERN	^[A-Za-z0-9_-]{43}$
FYD_NOTIFY_URL_PATTERN	^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/notify-relay/put$
FYD_NOTIFY_PROJECT	Metal
FYD_NOTIFY_TITLE_DEFAULT	Freedom Yield ops
FYD_NOTIFY_PRIORITY_WORDS	urgent=緊急 high=高 default=通常 low=低 min=最低
FYD_NOTIFY_PUT_TIMEOUT_SECONDS	10
FYD_NOTIFY_TEXT_MAX_CHARS	2000
FYD_NOTIFY_PUT_MAX_BYTES	8192
FYD_NOTIFY_SUCCESS_HTTP_CODE	204
FYD_NOTIFY_SPOOL_MAX_FILES	500
FYD_NOTIFY_SPOOL_MAX_AGE_DAYS	14
FYD_NOTIFY_INLINE_FLUSH_MAX	5
FYD_NOTIFY_CRON_FLUSH_MAX	50
FYD_NOTIFY_FLUSH_LOCK_NAME	.flush.lock
FYD_NOTIFY_FLUSH_LOCK_STALE_SECONDS	600
FYD_NOTIFY_DROPPED_FILE_NAME	dropped_count
FYD_NOTIFY_SPOOL_SCHEMA	metal.notify.spool
FYD_NOTIFY_DISPLAY_TZ	Asia/Tokyo
FYD_NOTIFY_LOG_TAG	metal-notify
FYD_NOTIFY_FLUSH_CRON_FILE	metal-notify-flush
FYD_NOTIFY_FLUSH_CRON_SCHEDULE	*/15 * * * *
FYD_NOTIFY_CONF_DIR_MODE	750
FYD_NOTIFY_CONF_FILE_MODE	640
FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST	2770
FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST	700
FYD_NOTIFY_SPOOL_FILE_UMASK_VALIDATOR_HOST	007
FYD_NOTIFY_SPOOL_FILE_UMASK_WEB_HOST	077
FYD_NOTIFY_VALIDATOR_JSON_REL	public/api/validator.json
FYD_NOTIFY_NOT_PLACED_WORDS	http_400 http_401 http_404 http_405 http_413 http_503 http_507 curl_6 curl_7 curl_35 curl_60 no_curl no_jq bad_text too_long no_token no_url bad_token bad_url bad_conf_perms
FYD_NOTIFY_ITEM_SPECIFIC_WORDS	http_400 http_413
TABLE
)"

functions_before="$(declare -F | wc -l | tr -d ' ')"
# shellcheck disable=SC1090
. "$CONFIG_UNDER_TEST"
functions_after="$(declare -F | wc -l | tr -d ' ')"

count=0
TAB="$(printf '\t')"
while IFS="$TAB" read -r name want; do
  [ -n "$name" ] || continue
  count=$((count + 1))
  if [ -z "${!name+x}" ]; then
    t_fail "config: $name is defined" "unset"
    continue
  fi
  t_assert_eq "config: $name value" "$want" "${!name}"
done <<< "$EXPECTED"
t_assert_eq "config: pinned name count" 34 "$count"

# no other FYD_NOTIFY_* name is defined (a stray name = a value somebody added without the table)
extra=''
for name in $(compgen -v | grep '^FYD_NOTIFY_'); do
  if ! printf '%s\n' "$EXPECTED" | cut -f1 | grep -qx "$name"; then extra="$extra $name"; fi
done
t_assert_eq "config: no name outside the table" "" "${extra# }"

t_assert_eq "config: defines no function" "$functions_before" "$functions_after"
t_assert_eq "config: no readonly" "0" "$(grep -c '^[[:space:]]*readonly\|declare -r' "$CONFIG_UNDER_TEST")"
t_assert_eq "config: no set -/shopt" "0" "$(grep -c '^[[:space:]]*\(set \|shopt \)' "$CONFIG_UNDER_TEST")"

t_summary "notify-config"
