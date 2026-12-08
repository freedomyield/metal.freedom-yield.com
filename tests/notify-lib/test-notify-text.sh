#!/usr/bin/env bash
# tests/notify-lib/test-notify-text.sh — contract of scripts/lib/notify-text.sh (spec 5.3, 5.5 (4), 6.2, 7).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Pure text work plus one temp dir; no network.
# NOTIFY_TEXT_UNDER_TEST=<path> tries another copy of the lib (the mutation net uses it; the copy sits beside notify-config.sh).
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
TEXT_UNDER_TEST="${NOTIFY_TEXT_UNDER_TEST:-$REPO_ROOT/scripts/lib/notify-text.sh}"
# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/notify-fakes.sh
. "$REPO_ROOT/tests/lib/notify-fakes.sh"
# shellcheck disable=SC1090
. "$TEXT_UNDER_TEST"

TMP_ROOT="$(tg_make_tmpdir notify-text-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
cleanup_all() { notify_fake_cleanup; tg_remove_tmpdir "$TMP_ROOT"; }
trap cleanup_all EXIT
notify_fake_setup "$TMP_ROOT"

NL=$'\n'

# repeat_char <char as printf escape> <count> — that many copies (bytes safe)
repeat_ascii() { head -c "$2" /dev/zero | tr '\0' "$1"; }
# sentence_chars <title> <body> — code points of "【project】title\nbody" (counted by jq, not bash)
sentence_chars() { printf '%s' "【${FYD_NOTIFY_PROJECT}】${1}$NL$2" | jq -Rs 'length'; }
json_bytes() { notify_text_json_object "$1" "$2" | LC_ALL=C wc -c | tr -d ' '; }

# --- priority words
for pair in urgent=緊急 high=高 default=通常 low=低 min=最低; do
  prio="${pair%%=*}"; word="${pair#*=}"
  t_assert_eq "title: $prio -> 【${word}】" "【${word}】T" "$(notify_text_build_title "$prio" T)"
done
t_assert_eq "title: unknown priority -> 【通常】" "【通常】T" "$(notify_text_build_title bogus T)"
t_assert_eq "title: empty priority -> 【通常】" "【通常】T" "$(notify_text_build_title '' T)"
t_assert_eq "normalize: known word kept" "high" "$(notify_text_normalize_priority high)"
t_assert_eq "normalize: unknown -> default" "default" "$(notify_text_normalize_priority URGENT)"
t_assert_eq "title: empty -> default title" "【高】$FYD_NOTIFY_TITLE_DEFAULT" "$(notify_text_build_title high '')"
t_assert_eq "title: blank-only -> default title" "【高】$FYD_NOTIFY_TITLE_DEFAULT" "$(notify_text_build_title high "  $NL ")"

# --- body
t_assert_eq "body: empty -> title" "My title" "$(notify_text_build_body 'My title' '')"
t_assert_eq "body: blank-only -> title" "My title" "$(notify_text_build_body 'My title' "  $NL ")"
t_assert_eq "body: empty and title empty -> default title" "$FYD_NOTIFY_TITLE_DEFAULT" "$(notify_text_build_body '' '')"
t_assert_eq "body: as is" "hello  world" "$(notify_text_build_body T 'hello  world')"
kept="$(notify_text_build_body T "line1${NL}line2$NL"; printf x)"
t_assert_eq "body: trailing newline kept" "line1${NL}line2${NL}x" "$kept"

# --- footer
repo="$TMP_ROOT/repo"; mkdir -p "$repo/public/api"
printf '{"uptime":{"network":99.5}}' > "$repo/public/api/validator.json"
t_assert_eq "footer: [Uptime] N%" "[Uptime] 99.5%" "$(notify_text_uptime_footer "$repo")"
t_assert_eq "footer: ignores the old suffix variable" "[Uptime] 99.5%" "$(NOTIFY_UPTIME_SUFFIX=' x' notify_text_uptime_footer "$repo")"
t_assert_eq "footer: no json -> empty" "" "$(notify_text_uptime_footer "$TMP_ROOT/none")"
printf '{"uptime":{}}' > "$repo/public/api/validator.json"
t_assert_eq "footer: no uptime -> empty" "" "$(notify_text_uptime_footer "$repo")"
printf '{"uptime":{"network":null}}' > "$repo/public/api/validator.json"
t_assert_eq "footer: null uptime -> empty" "" "$(notify_text_uptime_footer "$repo")"
printf '{"uptime":{"network":99.5}}' > "$repo/public/api/validator.json"

# --- time
t_assert_eq "format_jst: epoch 0" "1970-01-01 09:00" "$(notify_text_format_jst 0)"
t_assert_eq "format_jst: 3600" "1970-01-01 10:00" "$(notify_text_format_jst 3600)"
notify_text_format_jst abc >/dev/null 2>&1; t_assert_eq "format_jst: not a number -> rc 1" 1 "$?"
notify_text_format_jst '' >/dev/null 2>&1; t_assert_eq "format_jst: empty -> rc 1" 1 "$?"

# GNU date path: a fake date that answers "-d @epoch" like GNU date (and leaves BSD-only "-r" unused), keeping TZ from the caller
GNU_DIR="$TMP_ROOT/gnu-date"; mkdir -p "$GNU_DIR"
cat > "$GNU_DIR/date" <<'FAKE'
#!/bin/bash
if [ "$1" = -d ]; then echo used >> "$GNU_DATE_MARK"; e="${2#@}"; shift 2; /bin/date -d "@$e" "$@" 2>/dev/null || exec /bin/date -r "$e" "$@"; exit; fi
echo "bsd-only-flag-used" >> "$GNU_DATE_MARK"; exit 1
FAKE
chmod +x "$GNU_DIR/date"
GNU_DATE_MARK="$TMP_ROOT/gnu-date.mark"; export GNU_DATE_MARK
t_assert_eq "format_jst: GNU date path (-d @epoch) gives the display zone" "1970-01-01 09:00" "$(PATH="$GNU_DIR:$PATH" notify_text_format_jst 0)"
t_assert_eq "format_jst: the GNU path was the one used" "used" "$(cat "$GNU_DATE_MARK")"

# --- backlog note (exact sentences)
L1='（送れずに溜まっている知らせ 2 件・最も古いもの 1970-01-01 09:00 JST。続けて送り直します）'
L2='（溜めが一杯か古すぎて捨てた知らせ 3 件）'
t_assert_eq "backlog: count only" "$L1" "$(notify_text_backlog_note 2 0 0)"
t_assert_eq "backlog: dropped only" "$L2" "$(notify_text_backlog_note 0 '' 3)"
t_assert_eq "backlog: both = 2 lines" "$L1$NL$L2" "$(notify_text_backlog_note 2 0 3)"
t_assert_eq "backlog: count 1" '（送れずに溜まっている知らせ 1 件・最も古いもの 1970-01-01 09:00 JST。続けて送り直します）' "$(notify_text_backlog_note 1 0 0)"
t_assert_eq "backlog: dropped 1" '（溜めが一杯か古すぎて捨てた知らせ 1 件）' "$(notify_text_backlog_note 0 '' 1)"
t_assert_eq "backlog: none -> empty" "" "$(notify_text_backlog_note 0 '' 0)"
t_assert_eq "backlog: odd count -> treated as 0" "" "$(notify_text_backlog_note x '' y)"
L3='（送れずに脇へ移した知らせ 4 件。notify-report.sh で見られます）'
t_assert_eq "backlog: aside only" "$L3" "$(notify_text_backlog_note 0 '' 0 4)"
t_assert_eq "backlog: all three = 3 lines, aside last" "$L1$NL$L2$NL$L3" "$(notify_text_backlog_note 2 0 3 4)"
t_assert_eq "backlog: count and aside = 2 lines" "$L1$NL$L3" "$(notify_text_backlog_note 2 0 0 4)"
t_assert_eq "backlog: aside 1" '（送れずに脇へ移した知らせ 1 件。notify-report.sh で見られます）' "$(notify_text_backlog_note 0 '' 0 1)"
t_assert_eq "backlog: aside 0 -> nothing" "" "$(notify_text_backlog_note 0 '' 0 0)"
t_assert_eq "backlog: odd aside -> treated as 0" "" "$(notify_text_backlog_note 0 '' 0 z)"

# --- late line (exact; repeat 1/2 x maybe true/false)
t_assert_eq "late: repeat 1, sure" '（遅れ: 元は 1970-01-01 09:00 JST）' "$(notify_text_late_line 0 1 3600 false)"
t_assert_eq "late: repeat 1, maybe" '（遅れ: 元は 1970-01-01 09:00 JST・重複の恐れ）' "$(notify_text_late_line 0 1 3600 true)"
t_assert_eq "late: repeat 2, sure" '（遅れ: 元は 1970-01-01 09:00 JST・同じ知らせ 2 回・最後 10:00）' "$(notify_text_late_line 0 2 3600 false)"
t_assert_eq "late: repeat 2, maybe" '（遅れ: 元は 1970-01-01 09:00 JST・同じ知らせ 2 回・最後 10:00・重複の恐れ）' "$(notify_text_late_line 0 2 3600 true)"

# --- compose: shape
notify_text_compose high 'T' 'body' '' '' "$TMP_ROOT/none"
t_assert_eq "compose: rc 0" 0 "$?"
t_assert_eq "compose: title" "【高】T" "$NOTIFY_TEXT_TITLE"
t_assert_eq "compose: body without footer" "body" "$NOTIFY_TEXT_BODY"
notify_text_compose default 'T' 'body' '' '' "$repo"
t_assert_eq "compose: body with footer" "body${NL}${NL}[Uptime] 99.5%" "$NOTIFY_TEXT_BODY"
notify_text_compose default 'T' 'body' 'BEFORE' 'AFTER' "$repo"
t_assert_eq "compose: before, after, footer" "BEFORE${NL}body${NL}AFTER${NL}${NL}[Uptime] 99.5%" "$NOTIFY_TEXT_BODY"
notify_text_compose default 'T' 'body' 'BEFORE' '' "$TMP_ROOT/none"
t_assert_eq "compose: before only" "BEFORE${NL}body" "$NOTIFY_TEXT_BODY"
notify_text_compose default 'T' '' '' '' "$TMP_ROOT/none"
t_assert_eq "compose: empty body -> title" "T" "$NOTIFY_TEXT_BODY"
notify_text_compose default 'T' "a${NL}b$NL" '' '' "$TMP_ROOT/none"
t_assert_eq "compose: trailing newline of the body survives" "a${NL}b$NL" "$NOTIFY_TEXT_BODY"

# --- compose: length (2000 chars, 8192 bytes)
# the sentence is 13 chars before the body ("【Metal】" 7 + "【通常】T" 5 + newline 1): 1987 = exactly 2000
body_2000="$(repeat_ascii a 1987)"
t_assert_eq "limit: fixture is exactly 2000 chars" 2000 "$(sentence_chars '【通常】T' "$body_2000")"
notify_text_compose default T "$body_2000" '' '' "$TMP_ROOT/none"
t_assert_eq "limit: 2000 chars exactly -> rc 0" 0 "$?"
t_assert_eq "limit: 2000 chars exactly -> not cut" "$body_2000" "$NOTIFY_TEXT_BODY"
body_2001="$(repeat_ascii a 1988)"
t_assert_eq "limit: fixture is exactly 2001 chars" 2001 "$(sentence_chars '【通常】T' "$body_2001")"
notify_text_compose default T "$body_2001" '' '' "$TMP_ROOT/none"
t_assert_eq "limit: 2001 chars -> rc 0" 0 "$?"
t_assert_eq "limit: 2001 chars -> cut to exactly 2000" 2000 "$(sentence_chars "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_BODY")"
case "$NOTIFY_TEXT_BODY" in *'…（長すぎるため切りました・元は 1988 字）') t_pass "limit: 2001 chars -> mark with the original length" ;; *) t_fail "limit: 2001 chars -> mark with the original length" "$NOTIFY_TEXT_BODY" ;; esac
case "$NOTIFY_TEXT_BODY" in a*) t_pass "limit: 2001 chars -> head of the body kept" ;; *) t_fail "limit: 2001 chars -> head of the body kept" ;; esac

big="$(repeat_ascii b 5000)"
notify_text_compose default T "$big" 'BEFORE-LINE' 'AFTER-LINE' "$repo"
t_assert_eq "limit: long body with before/after/footer -> rc 0" 0 "$?"
t_assert_eq "limit: long body -> exactly 2000 chars (cut is as small as needed)" 2000 "$(sentence_chars "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_BODY")"
case "$NOTIFY_TEXT_BODY" in "BEFORE-LINE$NL"b*) t_pass "limit: before line is first and kept" ;; *) t_fail "limit: before line is first and kept" ;; esac
case "$NOTIFY_TEXT_BODY" in *"…（長すぎるため切りました・元は 5000 字）${NL}AFTER-LINE${NL}${NL}[Uptime] 99.5%") t_pass "limit: mark, then after line and footer, all kept" ;; *) t_fail "limit: mark, then after line and footer, all kept" ;; esac

# bytes: 1900 control chars are 1900 chars but 6 bytes each in JSON (\u0001) = 11400 > 8192, so the byte limit cuts
ctl="$(repeat_ascii '\001' 1900)"
t_assert_eq "bytes: fixture is within 2000 chars" 1 "$([ "$(sentence_chars '【通常】T' "$ctl")" -le 2000 ] && echo 1 || echo 0)"
t_assert_eq "bytes: fixture is over 8192 bytes" 1 "$([ "$(json_bytes '【通常】T' "$ctl")" -gt 8192 ] && echo 1 || echo 0)"
notify_text_compose default T "$ctl" '' '' "$TMP_ROOT/none"
t_assert_eq "bytes: rc 0" 0 "$?"
got_bytes="$(json_bytes "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_BODY")"
t_assert_eq "bytes: cut to within 8192 bytes" 1 "$([ "$got_bytes" -le 8192 ] && echo 1 || echo 0)"
t_assert_eq "bytes: cut is as small as needed (one more char would not fit)" 1 "$([ $((8192 - got_bytes)) -lt 6 ] && echo 1 || echo 0)"
t_assert_eq "bytes: still within 2000 chars" 1 "$([ "$(sentence_chars "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_BODY")" -le 2000 ] && echo 1 || echo 0)"
case "$NOTIFY_TEXT_BODY" in *'…（長すぎるため切りました・元は 1900 字）') t_pass "bytes: mark with the original length" ;; *) t_fail "bytes: mark with the original length" ;; esac

# multi-byte chars count as one char each: 2100 of 3-byte chars -> cut to 2000 chars
wide="$(for _ in $(seq 1 2100); do printf 'あ'; done)"
notify_text_compose default T "$wide" '' '' "$TMP_ROOT/none"
t_assert_eq "limit: 3-byte chars -> exactly 2000 chars" 2000 "$(sentence_chars "$NOTIFY_TEXT_TITLE" "$NOTIFY_TEXT_BODY")"

# cannot fit: the title alone is over the limit -> rc 1 (too_long)
huge_title="$(repeat_ascii t 2100)"
notify_text_compose default "$huge_title" 'body' '' '' "$TMP_ROOT/none"
t_assert_eq "limit: title alone over the limit -> rc 1" 1 "$?"
# cannot fit: no jq -> cannot measure -> rc 1 (safe side)
( PATH="$NOTIFY_FAKE_PATH_NOJQ"; notify_text_compose default T body '' '' "$TMP_ROOT/none" ) 2>/dev/null; t_assert_eq "no jq -> rc 1" 1 "$?"

# the text never reaches argv: the jq child sees it by environment only
t_assert_eq "text: no text in jq argv (jq calls take only --argjson numbers)" 0 "$(grep -c -- '--arg ' "$TEXT_UNDER_TEST")"

t_summary "notify-text"
