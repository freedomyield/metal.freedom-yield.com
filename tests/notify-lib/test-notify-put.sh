#!/usr/bin/env bash
# tests/notify-lib/test-notify-put.sh — contract of scripts/lib/notify-put.sh (spec 5.2, 6.2, 6.7 (join 2), 7).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. A fake curl/logger/stat in a temp dir; nothing leaves the machine.
# NOTIFY_PUT_UNDER_TEST=<path> tries another copy of the lib (the mutation net uses it; the copy sits beside notify-config.sh and notify-text.sh).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
PUT_UNDER_TEST="${NOTIFY_PUT_UNDER_TEST:-$REPO_ROOT/scripts/lib/notify-put.sh}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"
# shellcheck disable=SC1090
. "$PUT_UNDER_TEST"

TMP_ROOT="$(tg_make_tmpdir notify-put-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup_all() { notify_fake_cleanup; tg_remove_tmpdir "$TMP_ROOT"; }
trap cleanup_all EXIT
notify_fake_setup "$TMP_ROOT"
PATH="$NOTIFY_FAKE_PATH"

CONF_TOKEN="$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_TOKEN_FILE_NAME"
CONF_URL="$FYD_NOTIFY_CONF_DIR/$FYD_NOTIFY_URL_FILE_NAME"
NL=$'\n'
JSON="$(notify_put_build_json '【通常】T' 'hello')"
WORD=''; RC=0

# fresh — a clean fake host: valid conf, no overrides, nothing recorded, answer 204.
fresh() {
  notify_fake_reset_rec
  chmod u+rwx "$FYD_NOTIFY_CONF_DIR" 2>/dev/null; mkdir -p "$FYD_NOTIFY_CONF_DIR"
  notify_fake_write_conf
  NOTIFY_FAKE_STAT_UID_REAL=''; NOTIFY_FAKE_STAT_GID_DIR=''; NOTIFY_FAKE_STAT_GID_TOKEN=''; NOTIFY_FAKE_STAT_GID_URL=''
  NOTIFY_FAKE_CODE=204; NOTIFY_FAKE_CURL_RC=0
}

# count_of <fixed text> <file> — lines of the file holding that text (0 when the file is not there)
count_of() { if [ -f "$2" ]; then grep -c -F -- "$1" "$2"; else echo 0; fi; }

# send — one put of $JSON; sets WORD (stdout) and RC; stderr to rec/send.err.
send() {
  WORD="$(notify_put_send_once "$JSON" 2> "$NOTIFY_FAKE_REC/send.err")"
  RC=$?
}

# expect <name> <word> <rc> — after send. A failure that is decided before the put must not have called curl.
expect() {
  t_assert_eq "$1: word" "$2" "$WORD"
  t_assert_eq "$1: rc" "$3" "$RC"
}
expect_no_put() { t_assert_eq "$1: curl not called" 0 "$(notify_fake_put_count)"; }

# --- success
fresh; send
expect "204" "" 0
t_assert_eq "204: exactly one put" 1 "$(notify_fake_put_count)"
t_assert_eq "204: the body sent is the json" "$JSON" "$(sed -n 1p "$NOTIFY_FAKE_REC/puts.jsonl")"
t_assert_eq "204: project is Metal" "Metal" "$(notify_fake_put_field 1 project)"
t_assert_eq "204: title" "【通常】T" "$(notify_fake_put_field 1 title)"
t_assert_eq "204: body" "hello" "$(notify_fake_put_field 1 body)"
t_assert_eq "204: exactly 3 keys in the put body" '["body","project","title"]' "$(sed -n 1p "$NOTIFY_FAKE_REC/puts.jsonl" | jq -c 'keys')"
t_assert_eq "204: nothing on stderr" 0 "$(wc -c < "$NOTIFY_FAKE_REC/send.err" | tr -d ' ')"

# --- the token and URL stay out of argv, env, stderr and logger; they reach curl only through -K
t_assert_eq "secrets: token reaches curl through -K, in both headers (so the greps below are not vacuous)" 2 "$(count_of "$NOTIFY_FAKE_TOKEN" "$NOTIFY_FAKE_REC/config.log")"
t_assert_eq "secrets: token not in argv" 0 "$(count_of "$NOTIFY_FAKE_TOKEN" "$NOTIFY_FAKE_REC/argv.log")"
t_assert_eq "secrets: url not in argv" 0 "$(count_of "$NOTIFY_FAKE_URL" "$NOTIFY_FAKE_REC/argv.log")"
t_assert_eq "secrets: curl is given -K" 1 "$(grep -c -x -- '-K' "$NOTIFY_FAKE_REC/argv.log")"
t_assert_eq "secrets: token not in env" 0 "$(count_of "$NOTIFY_FAKE_TOKEN" "$NOTIFY_FAKE_REC/env.log")"
t_assert_eq "secrets: token not in stderr" 0 "$(count_of "$NOTIFY_FAKE_TOKEN" "$NOTIFY_FAKE_REC/send.err")"
t_assert_eq "secrets: no logger line has the token" 0 "$(count_of "$NOTIFY_FAKE_TOKEN" "$NOTIFY_FAKE_REC/logger.log")"

# --- every other answer: one word, rc 1 (never a 0)
for code in 400 401 404 405 413 500 503 507; do
  fresh; NOTIFY_FAKE_CODE="$code"; send
  expect "http $code" "http_$code" 1
done
fresh; NOTIFY_FAKE_CODE=200; send; expect "http 200 is not success" "http_200" 1
fresh; NOTIFY_FAKE_CODE=000; send; expect "code 000 with rc 0" "curl_0" 1
fresh; NOTIFY_FAKE_CODE=; send; expect "empty code with rc 0" "curl_0" 1

# --- curl's own failures
for rc in 6 28 7 35 52 56 60; do
  fresh; NOTIFY_FAKE_CODE=000; NOTIFY_FAKE_CURL_RC="$rc"; send
  expect "curl rc $rc" "curl_$rc" 1
done

# a failing curl is a failure even when it printed the success number (the exit number is checked first)
for rc in 28 56; do
  fresh; NOTIFY_FAKE_CODE=204; NOTIFY_FAKE_CURL_RC="$rc"; send
  expect "curl rc $rc after printing 204" "curl_$rc" 1
done

# --- tools
fresh; WORD="$(PATH="$NOTIFY_FAKE_PATH_NOCURL" notify_put_send_once "$JSON" 2>/dev/null)"; RC=$?
expect "no curl" "no_curl" 1
fresh; WORD="$(PATH="$NOTIFY_FAKE_PATH_NOJQ" notify_put_send_once "$JSON" 2>/dev/null)"; RC=$?
expect "no jq" "no_jq" 1
expect_no_put "no jq"

# --- conf: missing, empty, odd shapes (permissions are fine in these)
conf_case() { # <name> <word> — after the file was changed
  send; expect "$1" "$2" 1; expect_no_put "$1"
}
fresh; rm -f "$CONF_TOKEN"; conf_case "token missing" no_token
fresh; : > "$CONF_TOKEN"; chmod 640 "$CONF_TOKEN"; conf_case "token empty" no_token
fresh; printf '%s\n' 'too-short' > "$CONF_TOKEN"; conf_case "token wrong shape (short)" bad_token
fresh; printf '%s\n' "${NOTIFY_FAKE_TOKEN}X" > "$CONF_TOKEN"; conf_case "token wrong shape (44 chars)" bad_token
fresh; printf '%s\n' "${NOTIFY_FAKE_TOKEN%?}!" > "$CONF_TOKEN"; conf_case "token wrong shape (a bad char)" bad_token
fresh; printf '%s\0%s\n' "${NOTIFY_FAKE_TOKEN%??}" "ab" > "$CONF_TOKEN"; conf_case "token with a NUL byte" bad_token
fresh; printf '%s\n\n' "$NOTIFY_FAKE_TOKEN" > "$CONF_TOKEN"; conf_case "token with two newlines" bad_token
fresh; rm -f "$CONF_URL"; conf_case "url missing" no_url
fresh; : > "$CONF_URL"; chmod 640 "$CONF_URL"; conf_case "url empty" no_url
fresh; printf '%s\n' 'http://ops.example.invalid/notify-relay/put' > "$CONF_URL"; conf_case "url http (not https)" bad_url
fresh; printf '%s\n' 'https://127.0.0.1:8443/notify-relay/put' > "$CONF_URL"; send; expect "url with a numeric host and a port is a valid shape" "" 0
fresh; printf '%s\n' 'https://ops.example.invalid/other/put' > "$CONF_URL"; conf_case "url wrong path" bad_url
fresh; printf '%s\n' 'https://ops.example.invalid/notify-relay/put/' > "$CONF_URL"; conf_case "url trailing slash" bad_url
fresh; printf '%s\n' 'https://ops.example.invalid/notify-relay/put?x=1' > "$CONF_URL"; conf_case "url with a query" bad_url
fresh; printf '%s\n' 'https://ops.example.invalid:99999999/notify-relay/put' > "$CONF_URL"; conf_case "url with a long port" bad_url
fresh; printf '%s\n' 'https://a b.example.invalid/notify-relay/put' > "$CONF_URL"; conf_case "url with a space" bad_url
fresh; rm -rf "$FYD_NOTIFY_CONF_DIR"; conf_case "conf dir missing" no_token
fresh; mkdir -p "$FYD_NOTIFY_CONF_DIR"; notify_fake_write_conf; chmod 000 "$FYD_NOTIFY_CONF_DIR"; conf_case "conf dir unreadable" no_token
chmod 750 "$FYD_NOTIFY_CONF_DIR"

# --- conf: permissions (the values are valid; only the permission is wrong)
fresh; chmod 644 "$CONF_TOKEN"; conf_case "token 644 (other can read)" bad_conf_perms
fresh; chmod 660 "$CONF_TOKEN"; conf_case "token 660 (group can write)" bad_conf_perms
fresh; chmod 604 "$CONF_TOKEN"; conf_case "token 604 (other can read)" bad_conf_perms
fresh; chmod 602 "$CONF_TOKEN"; conf_case "token 602 (other can write)" bad_conf_perms
fresh; chmod 664 "$CONF_URL"; conf_case "url 664 (group can write)" bad_conf_perms
fresh; chmod 644 "$CONF_URL"; conf_case "url 644 (other can read)" bad_conf_perms
fresh; chmod 770 "$FYD_NOTIFY_CONF_DIR"; conf_case "dir 770 (group can write)" bad_conf_perms; chmod 750 "$FYD_NOTIFY_CONF_DIR"
fresh; chmod 755 "$FYD_NOTIFY_CONF_DIR"; conf_case "dir 755 (other can read)" bad_conf_perms; chmod 750 "$FYD_NOTIFY_CONF_DIR"
fresh; chmod 757 "$FYD_NOTIFY_CONF_DIR"; conf_case "dir 757 (other can write)" bad_conf_perms; chmod 750 "$FYD_NOTIFY_CONF_DIR"
fresh; NOTIFY_FAKE_STAT_GID_TOKEN=424242; conf_case "token group differs from the dir group" bad_conf_perms
fresh; NOTIFY_FAKE_STAT_GID_URL=424242; conf_case "url group differs from the dir group" bad_conf_perms
fresh; NOTIFY_FAKE_STAT_GID_DIR=424242; conf_case "dir group differs from the files' group" bad_conf_perms
fresh; NOTIFY_FAKE_STAT_UID_REAL='token'; conf_case "token owner is not uid 0" bad_conf_perms
fresh; NOTIFY_FAKE_STAT_UID_REAL='url'; conf_case "url owner is not uid 0" bad_conf_perms
fresh; NOTIFY_FAKE_STAT_UID_REAL='dir'; conf_case "dir owner is not uid 0" bad_conf_perms
# a loose permission wins over a bad value (a loosely protected secret is not even read) and still sends nothing
fresh; chmod 644 "$CONF_TOKEN"; printf '%s\n' 'short' > "$CONF_TOKEN"; chmod 644 "$CONF_TOKEN"; conf_case "token 644 and wrong shape" bad_conf_perms
# the group is only asked to be equal: a group other than the user's primary group works when dir and files share it
fresh; NOTIFY_FAKE_STAT_GID_DIR=424242; NOTIFY_FAKE_STAT_GID_TOKEN=424242; NOTIFY_FAKE_STAT_GID_URL=424242; send
expect "same group on dir and files (any group)" "" 0

# --- conf is read on every call (nothing cached)
# (called in this shell, not in $(...), so a cached variable would survive between the two calls)
fresh
notify_put_send_once "$JSON" > "$NOTIFY_FAKE_REC/word1" 2>/dev/null; RC=$?
t_assert_eq "first call: rc" 0 "$RC"
printf '%s\n' 'short' > "$CONF_TOKEN"; chmod 640 "$CONF_TOKEN"
notify_put_send_once "$JSON" > "$NOTIFY_FAKE_REC/word2" 2>/dev/null; RC=$?
t_assert_eq "second call sees the changed token: rc" 1 "$RC"
t_assert_eq "second call sees the changed token: word" bad_token "$(cat "$NOTIFY_FAKE_REC/word2")"
printf '%s\n' "$NOTIFY_FAKE_TOKEN" > "$CONF_TOKEN"; chmod 640 "$CONF_TOKEN"
rm -f "$CONF_URL"
notify_put_send_once "$JSON" > "$NOTIFY_FAKE_REC/word3" 2>/dev/null; RC=$?
t_assert_eq "third call sees the removed url: word" no_url "$(cat "$NOTIFY_FAKE_REC/word3")"
WORD=''; RC=1
t_assert_eq "no cached token: no second put" 1 "$(notify_fake_put_count)"

# --- build json
fresh
obj="$(notify_put_build_json 'T"q' "line1${NL}line2 \\ "$'\t'"あ😀${NL}")"; rc=$?
t_assert_eq "json: rc 0" 0 "$rc"
t_assert_eq "json: keys" '["body","project","title"]' "$(printf '%s' "$obj" | jq -c keys)"
t_assert_eq "json: one line" 1 "$(printf '%s\n' "$obj" | wc -l | tr -d ' ')"
t_assert_eq "json: title round-trips" 'T"q' "$(printf '%s' "$obj" | jq -j .title)"
t_assert_eq "json: body round-trips exactly (trailing newline too)" "line1${NL}line2 \\ "$'\t'"あ😀${NL}"x "$(printf '%s' "$obj" | jq -j .body; printf x)"
t_assert_eq "json: project" "Metal" "$(printf '%s' "$obj" | jq -j .project)"
notify_put_build_json 'T' $'bad\xff' >/dev/null 2>&1; t_assert_eq "json: invalid UTF-8 in the body -> rc 1" 1 "$?"
notify_put_build_json $'bad\xff' 'b' >/dev/null 2>&1; t_assert_eq "json: invalid UTF-8 in the title -> rc 1" 1 "$?"
( PATH="$NOTIFY_FAKE_PATH_NOJQ"; notify_put_build_json T b >/dev/null 2>&1 ); t_assert_eq "json: no jq -> rc 1" 1 "$?"

# --- is_ambiguous: 0 = maybe delivered
for word in http_200 http_500 http_502 http_504 http_301 curl_28 curl_52 curl_56 curl_0 curl_1 curl_99 bogus ''; do
  notify_put_is_ambiguous "$word"; t_assert_eq "ambiguous: '$word' is ambiguous (0)" 0 "$?"
done
for word in http_400 http_401 http_404 http_405 http_413 http_503 http_507 curl_6 curl_7 curl_35 curl_60 no_curl no_jq bad_text too_long no_token no_url bad_token bad_url bad_conf_perms; do
  notify_put_is_ambiguous "$word"; t_assert_eq "ambiguous: '$word' is known not placed (1)" 1 "$?"
done
# --- is_item_specific
for word in http_400 http_413; do
  notify_put_is_item_specific "$word"; t_assert_eq "item-specific: $word (0)" 0 "$?"
done
for word in http_401 http_404 http_405 http_500 http_503 http_507 curl_6 curl_28 no_token bad_conf_perms bogus ''; do
  notify_put_is_item_specific "$word"; t_assert_eq "item-specific: '$word' is not (1)" 1 "$?"
done

# --- the permission check does not depend on the caller's cwd (GNU find fails when the cwd is unreadable)
# A fake find that, like GNU find, exits 1 when it starts in a directory it cannot read.
FAKE_FIND_DIR="$TMP_ROOT/fakefind"; mkdir -p "$FAKE_FIND_DIR"
REAL_FIND="$(command -v find)"
printf '#!/bin/bash\nls . >/dev/null 2>&1 || exit 1\nexec "%s" "$@"\n' "$REAL_FIND" > "$FAKE_FIND_DIR/find"
chmod +x "$FAKE_FIND_DIR/find"
UNREADABLE_CWD="$TMP_ROOT/unreadable-cwd"; mkdir -p "$UNREADABLE_CWD"
# the cwd is entered first and made unreadable afterwards, like /root under runuser (inherited, no access)
perms_from_unreadable_cwd() { chmod 700 "$UNREADABLE_CWD"; ( cd "$UNREADABLE_CWD" && chmod 000 . && PATH="$FAKE_FIND_DIR:$NOTIFY_FAKE_PATH" notify_put_perms_ok "$1" ) 2>/dev/null; }
fresh; perms_from_unreadable_cwd "$CONF_TOKEN"; t_assert_eq "cwd unreadable: token with right perms is ok" 0 "$?"
fresh; chmod 644 "$CONF_TOKEN"; perms_from_unreadable_cwd "$CONF_TOKEN"; t_assert_eq "cwd unreadable: token 644 is still not ok" 1 "$?"
chmod 700 "$UNREADABLE_CWD"

t_summary "notify-put"
