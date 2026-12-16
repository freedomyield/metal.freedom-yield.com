#!/usr/bin/env bash
# shellcheck disable=SC2016  # the mutant texts are literal on purpose
# tests/notify-lib/mutants-notify-lib.sh — mutation net for scripts/lib/notify-{config,text,put}.sh (tier 2).
# What: copies the three libs to a temp dir, breaks ONE literal piece of one copy per mutant, runs the three tests of
#   tests/notify-lib/ against that copy; every mutant must make at least one test FAIL (killed).
# Gate: run by hand before merging, ALWAYS inside safe-run (constitution 6 #23):
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <this worktree> -- bash tests/notify-lib/mutants-notify-lib.sh
# Not in the pre-push suite: the name is not test-*.sh so tests/run-all-tests.sh skips it.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Edits only temp copies; the real scripts are never written.
# PASS = the unmutated copy passes all three tests, every replacement really changed its copy, and every mutant is killed.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
LIB_SRC="$REPO_ROOT/scripts/lib"
TEST_DIR="$REPO_ROOT/tests/notify-lib"
WORK="$(tg_make_tmpdir notify-lib-mutants)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; tg_remove_tmpdir "$WORK"' EXIT

MUTANT_INDEX=0
SURVIVED=0
NOOP=0
KILLED=0

# run_tests <lib dir> <log prefix> — runs the three tests against that copy; prints the names of the tests that failed.
run_tests() {
  local dir="$1" prefix="$2" failed='' name
  for name in config text put; do
    if ! NOTIFY_CONFIG_UNDER_TEST="$dir/notify-config.sh" NOTIFY_TEXT_UNDER_TEST="$dir/notify-text.sh" NOTIFY_PUT_UNDER_TEST="$dir/notify-put.sh" \
      bash "$TEST_DIR/test-notify-$name.sh" > "$prefix-$name.log" 2>&1; then
      failed="$failed $name"
    fi
  done
  printf '%s' "${failed# }"
}

# mutant <name> <config|text|put> <old text> <new text> — replaces the first literal <old text> in that copy.
mutant() {
  local name="$1" file="$2" old="$3" new="$4" dir failed
  MUTANT_INDEX=$((MUTANT_INDEX + 1))
  dir="$WORK/m$MUTANT_INDEX"
  mkdir -p "$dir"
  cp "$LIB_SRC/notify-config.sh" "$LIB_SRC/notify-text.sh" "$LIB_SRC/notify-put.sh" "$dir/"
  MUT_OLD="$old" MUT_NEW="$new" perl -0777 -i -pe 'BEGIN { $o = $ENV{MUT_OLD}; $n = $ENV{MUT_NEW}; } s/\Q$o\E/$n/' "$dir/notify-$file.sh"
  if cmp -s "$LIB_SRC/notify-$file.sh" "$dir/notify-$file.sh"; then
    echo "FAIL - mutant [$name]: the replacement did not change the copy (net would be empty)"
    NOOP=$((NOOP + 1))
    return
  fi
  failed="$(run_tests "$dir" "$WORK/log-$MUTANT_INDEX")"
  if [ -z "$failed" ]; then
    echo "FAIL - mutant [$name] SURVIVED (all three tests passed)"
    SURVIVED=$((SURVIVED + 1))
  else
    echo "ok   - mutant [$name] killed by: $failed"
    KILLED=$((KILLED + 1))
  fi
}

# the unmutated copy must pass first, otherwise "killed" means nothing
mkdir -p "$WORK/base"
cp "$LIB_SRC/notify-config.sh" "$LIB_SRC/notify-text.sh" "$LIB_SRC/notify-put.sh" "$WORK/base/"
base_failed="$(run_tests "$WORK/base" "$WORK/log-base")"
if [ -n "$base_failed" ]; then
  echo "FAIL - baseline: the unmutated libs fail: $base_failed"
  exit 1
fi
echo "ok   - baseline passes"

# ---- put: permissions (a)
mutant "a1 file permission check removed" put \
  "  notify_put_perms_ok \"\$path\" \"\$dir_gid\" || { printf 'bad_conf_perms'; return 1; }" '  :'
mutant "a2 dir permission check removed" put \
  "  notify_put_perms_ok \"\$conf_dir\" || { printf 'bad_conf_perms'; return 1; }" '  :'
mutant "a3 file group = dir group check removed" put \
  'if [ "$#" -ge 2 ]; then [ "$gid" = "$2" ] || return 1; fi' ':'
mutant "a4 owner uid 0 check removed" put \
  '[ "$uid" = 0 ] || return 1' ':'
mutant "a5 group-write bit no longer checked" put \
  ' -o -perm -0020' ''
mutant "a6 other-read bit no longer checked" put \
  '-perm -0004 -o ' ''
# ---- put: token never in argv, env, stderr (b)
mutant "b1 token in an Authorization argument instead of -K" put \
  '-K <(notify_put_write_curl_config "$NOTIFY_PUT_URL" "$NOTIFY_PUT_TOKEN")' '-H "Authorization: Bearer $NOTIFY_PUT_TOKEN" "$NOTIFY_PUT_URL"'
mutant "b2 token exported to the environment" put \
  'NOTIFY_PUT_TOKEN="$NOTIFY_PUT_VALUE"' 'export NOTIFY_PUT_TOKEN="$NOTIFY_PUT_VALUE"'
mutant "b3 token printed to stderr" put \
  'NOTIFY_PUT_TOKEN="$NOTIFY_PUT_VALUE"' 'NOTIFY_PUT_TOKEN="$NOTIFY_PUT_VALUE"; printf "%s\n" "$NOTIFY_PUT_TOKEN" >&2'
# ---- put: answers (d)
mutant "d1 any 3-digit answer is success" put \
  'if [ "$http_code" = "$FYD_NOTIFY_SUCCESS_HTTP_CODE" ]; then return 0; fi' 'if [[ "$http_code" =~ ^[1-9][0-9]{2}$ ]]; then return 0; fi'
mutant "d2 503 is success too" put \
  'if [ "$http_code" = "$FYD_NOTIFY_SUCCESS_HTTP_CODE" ]; then return 0; fi' 'if [ "$http_code" = "$FYD_NOTIFY_SUCCESS_HTTP_CODE" ] || [ "$http_code" = 503 ]; then return 0; fi'
mutant "d3 curl failure number ignored" put \
  "if [ \"\$curl_rc\" -ne 0 ]; then printf 'curl_%s' \"\$curl_rc\"; return 1; fi" ':'
mutant "d4 curl word loses its number" put \
  "if [ \"\$curl_rc\" -ne 0 ]; then printf 'curl_%s' \"\$curl_rc\"; return 1; fi" "if [ \"\$curl_rc\" -ne 0 ]; then printf 'curl_x'; return 1; fi"
mutant "d5 http word loses its code" put \
  "printf 'http_%s' \"\$http_code\"; return 1; fi" "printf 'http_xxx'; return 1; fi"
mutant "d6 no_curl is not reported" put \
  "command -v curl >/dev/null 2>&1 || { printf 'no_curl'; return 1; }" ':'
# ---- put: ambiguous / item-specific (e)
mutant "e1 curl_28 counted as not placed" config \
  'curl_60 no_curl' 'curl_60 curl_28 no_curl'
mutant "e2 an unknown word counted as not placed" put \
  '  return 0
}

# notify_put_is_item_specific' '  return 1
}

# notify_put_is_item_specific'
mutant "e3 http_500 counted as not placed" config \
  'http_507 curl_6' 'http_507 http_500 curl_6'
mutant "e4 http_503 counted as item-specific" config \
  "FYD_NOTIFY_ITEM_SPECIFIC_WORDS='http_400 http_413'" "FYD_NOTIFY_ITEM_SPECIFIC_WORDS='http_400 http_413 http_503'"
mutant "e5 http_401 dropped from the not-placed words" config \
  'http_400 http_401 http_404' 'http_400 http_404'
# ---- put: conf reading
mutant "f1 conf read once, then cached" put \
  '  notify_put_load_conf || return 1
  command -v curl' '  [ -n "$NOTIFY_PUT_TOKEN" ] || notify_put_load_conf || return 1
  command -v curl'
mutant "f2 token shape not checked" put \
  "[[ \"\$NOTIFY_PUT_VALUE\" =~ \$pattern ]] || { printf '%s' \"\$bad_word\"; return 1; }" ':'
mutant "f3 empty file not told apart (empty = bad)" put \
  "    1|2) printf '%s' \"\$missing_word\"; return 1 ;;" "    1) printf '%s' \"\$missing_word\"; return 1 ;;
    2) printf '%s' \"\$bad_word\"; return 1 ;;"
mutant "f4 NUL byte not refused" put \
  '[ "$((size + 0))" -eq "${#raw}" ] || return 3' ':'
mutant "f5 missing conf dir not reported" put \
  "|| { printf 'no_token'; return 1; }
  notify_put_perms_ok \"\$conf_dir\"" '|| :
  notify_put_perms_ok "$conf_dir"'
mutant "f6 url shape loosened" config \
  "FYD_NOTIFY_URL_PATTERN='^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/notify-relay/put\$'" "FYD_NOTIFY_URL_PATTERN='^https?://.*\$'"
# ---- put: json
mutant "g1 body round-trip not checked" put \
  '  [ "${back%x}" = "${2:-}" ] || return 1' '  :'
mutant "g2 title round-trip not checked" put \
  '  [ "${back%x}" = "${1:-}" ] || return 1' '  :'
mutant "g4 project name changed" config \
  "FYD_NOTIFY_PROJECT='Metal'" "FYD_NOTIFY_PROJECT='Metal2'"
# ---- text: cut (c)
mutant "c1 cut removed (never shortens)" text \
  'notify_text_fit_limits() {' 'notify_text_fit_limits() {
  NOTIFY_TEXT_BODY="$NOTIFY_TEXT_PART_HEAD$NOTIFY_TEXT_PART_MAIN$NOTIFY_TEXT_PART_TAIL"; return 0'
mutant "c2 byte limit not checked" text \
  ' && [ "$bytes" -le "$FYD_NOTIFY_PUT_MAX_BYTES" ]' ''
mutant "c3 char limit not checked" text \
  '[ "$chars" -le "$FYD_NOTIFY_TEXT_MAX_CHARS" ] && [ "$bytes"' '[ "$bytes"'
mutant "c4 char limit off by one (2000 is cut)" text \
  '[ "$chars" -le "$FYD_NOTIFY_TEXT_MAX_CHARS" ] && [ "$bytes"' '[ "$chars" -lt "$FYD_NOTIFY_TEXT_MAX_CHARS" ] && [ "$bytes"'
mutant "c5 char limit in config raised by one" config \
  'FYD_NOTIFY_TEXT_MAX_CHARS=2000' 'FYD_NOTIFY_TEXT_MAX_CHARS=2001'
mutant "c6 byte limit in config raised" config \
  'FYD_NOTIFY_PUT_MAX_BYTES=8192' 'FYD_NOTIFY_PUT_MAX_BYTES=16384'
mutant "c7 after line and footer cut with the body" text \
  '    candidate="$NOTIFY_TEXT_PART_HEAD${candidate%x}$NOTIFY_TEXT_PART_TAIL"' '    candidate="$NOTIFY_TEXT_PART_HEAD${candidate%x}"'
mutant "c8 final body loses the after line and footer" text \
  '  NOTIFY_TEXT_BODY="$NOTIFY_TEXT_PART_HEAD${candidate%x}$NOTIFY_TEXT_PART_TAIL"
  return 0' '  NOTIFY_TEXT_BODY="$NOTIFY_TEXT_PART_HEAD${candidate%x}"
  return 0'
mutant "c9 final body loses the before line" text \
  '  NOTIFY_TEXT_BODY="$NOTIFY_TEXT_PART_HEAD${candidate%x}$NOTIFY_TEXT_PART_TAIL"
  return 0' '  NOTIFY_TEXT_BODY="${candidate%x}$NOTIFY_TEXT_PART_TAIL"
  return 0'
mutant "c10 mark shows the wrong original length" text \
  '"$NOTIFY_TEXT_TRUNCATED_FORMAT" "$main_chars"' '"$NOTIFY_TEXT_TRUNCATED_FORMAT" "0"'
mutant "c11 cut is not maximal" text \
  '      best="$mid"' '      best=$((mid - 1))'
mutant "c12 nothing fits is reported as fits" text \
  '  [ "$best" -ge 0 ] || return 1' '  [ "$best" -ge 0 ] || best=0'
mutant "c13 mark missing" text \
  "NOTIFY_TEXT_TRUNCATED_FORMAT='…（長すぎるため切りました・元は %s 字）'" "NOTIFY_TEXT_TRUNCATED_FORMAT='%s'"
mutant "c14 chars counted in bytes" text \
  '"\n" + env.NOTIFY_TEXT_ENV_BODY) | length' '"\n" + env.NOTIFY_TEXT_ENV_BODY) | utf8bytelength'
# ---- text: pieces
mutant "t1 empty body no longer becomes the title" text \
  '  if notify_text_is_blank "$body"; then
    if notify_text_is_blank "$title"' '  if false; then
    if notify_text_is_blank "$title"'
mutant "t2 blank title no longer becomes the default" text \
  '  if notify_text_is_blank "$title"; then title="$FYD_NOTIFY_TITLE_DEFAULT"; fi' '  :'
mutant "t3 unknown priority not normalized" text \
  "    *) printf 'default' ;;" '    *) printf "%s" "${1:-}" ;;'
mutant "t4 priority words changed" config \
  'high=高 default=通常' 'high=重要 default=通常'
mutant "t5 old suffix variable read again" text \
  "printf '[Uptime] %s%%' \"\$uptime_value\"" "printf '[Uptime] %s%%%s' \"\$uptime_value\" \"\${NOTIFY_UPTIME_SUFFIX:-}\""
mutant "t7 time shown in UTC (GNU date path)" text \
  'TZ="$FYD_NOTIFY_DISPLAY_TZ" date -d' 'TZ=UTC date -d'
mutant "t8 time shown in UTC (BSD date path)" text \
  'TZ="$FYD_NOTIFY_DISPLAY_TZ" date -r' 'TZ=UTC date -r'
mutant "t9 display zone changed in config" config \
  "FYD_NOTIFY_DISPLAY_TZ='Asia/Tokyo'" "FYD_NOTIFY_DISPLAY_TZ='UTC'"
mutant "t10 late line never says maybe delivered" text \
  'if [ "$maybe" = true ]; then' 'if false; then'
mutant "t11 late line says maybe delivered for false" text \
  'if [ "$maybe" = true ]; then' 'if true; then'
mutant "t12 repeat part needs 3" text \
  'if [ "$repeat" -ge 2 ]; then' 'if [ "$repeat" -ge 3 ]; then'
mutant "t13 repeat part always shown" text \
  'if [ "$repeat" -ge 2 ]; then' 'if true; then'
mutant "t14 backlog line needs 2" text \
  'if [ "$count" -ge 1 ]; then' 'if [ "$count" -ge 2 ]; then'
mutant "t15 dropped line needs 2" text \
  'if [ "$dropped" -ge 1 ]; then' 'if [ "$dropped" -ge 2 ]; then'
mutant "t16 two backlog lines run together" text \
  "    [ -z \"\$note\" ] || note=\"\$note\"\$'\\n'" '    :'
mutant "t17 before line has no newline" text \
  "NOTIFY_TEXT_PART_HEAD=\"\$before\"\$'\\n'; fi" "NOTIFY_TEXT_PART_HEAD=\"\$before \"; fi"
mutant "t18 footer glued without a blank line" text \
  "NOTIFY_TEXT_PART_TAIL=\"\$NOTIFY_TEXT_PART_TAIL\"\$'\\n\\n'\"\$footer\"" "NOTIFY_TEXT_PART_TAIL=\"\$NOTIFY_TEXT_PART_TAIL\"\$'\\n'\"\$footer\""
mutant "t19 body trailing newline lost" text \
  '  main="$(notify_text_build_body "$title" "$body"; printf x)"' '  main="$(notify_text_build_body "$title" "$body")x"'
mutant "t20 backlog text changed" text \
  '最も古いもの' '最古の物'
mutant "t21 late text changed" text \
  '（遅れ: 元は' '（遅れ 元は'
mutant "t22 default title changed" config \
  "FYD_NOTIFY_TITLE_DEFAULT='Freedom Yield ops'" "FYD_NOTIFY_TITLE_DEFAULT='ops'"
mutant "t23 the moved-aside line is never added (review-1 type B)" text \
  'if [ "$aside" -ge 1 ]; then' 'if false; then'
mutant "t24 the moved-aside line needs 2" text \
  'if [ "$aside" -ge 1 ]; then' 'if [ "$aside" -ge 2 ]; then'
mutant "t25 the moved-aside text changed" text \
  '脇へ移した知らせ' '脇の知らせ'

total=$((KILLED + SURVIVED + NOOP))
echo "mutants: total=$total killed=$KILLED survived=$SURVIVED noop=$NOOP"
[ "$SURVIVED" -eq 0 ] && [ "$NOOP" -eq 0 ] && [ "$total" -gt 0 ]
