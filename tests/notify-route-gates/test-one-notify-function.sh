#!/usr/bin/env bash
# shellcheck disable=SC2016  # the bash -c texts are single-quoted on purpose (they expand in the child shell)
# tests/notify-route-gates/test-one-notify-function.sh — gate 15 of the notify single route (spec 1.2 and 11 章 性質 15).
# One function sends a notice and it has one call shape, anywhere in scripts/ bin/ tests/ .github/ (the fakes of the tests too):
#   (a) the definitions of the notice function: exactly one, fyd_notify, in scripts/lib/side-effects.sh (a same-name stub of a test is an
#       allow pair of one-notify.allow, and the number in scripts/ bin/ stays exactly 1)
#   (b) alert, notify_or_keep, attempt_notify, retryable_notify_rc are not defined anywhere
#   (b2) none of the old four is called at a command position (a word inside a message text is not a call)
#   (c) no word that starts with a dash (bare or in quotes) follows fyd_notify
#   (c2) the one call shape: every place the name fyd_notify stands as a call (a comment line is not one) reads
#        fyd_notify <priority word | "$name"> <title> <body>: every argument word is split out (a name line continued with \ is joined),
#        exactly 3 words, no word in any place hands "$@" / $* on whole, the first word is no dash word; anything else (a text that cannot be
#        split included) is a hit. The shape is closed (one form passes, all else fails), not a list of bad forms.
#   (d) no place runs a sender CLI directly (a variable that holds a sender, or a bash call of the old sender script)
#   (e) no place reads or writes the delegate env names (FYD_, WATCH_, ANCHOR_ + NOTIFY, or the bare name with an equal sign); a name that starts
#       FYD_NOTIFY_ is a value of the definition table and is not this
#   (f) fyd_notify with 2 arguments and with 4 arguments ends 64 (live and dry)
# A hit goes through one-notify.allow (check id, file, fixed string of the hit line); a hit that no pair covers, a pair that hits nothing,
# a bad pair (a check id that is not one of this gate's six included), an unreadable list, or a search that could not run = FAIL (safe side). One count line per check.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Read-only on the repo; (f) runs the library in a clean environment with no network tool in PATH.
# Usage: bash tests/notify-route-gates/test-one-notify-function.sh   (GATE_REPO_ROOT=<copy of the repo> scans a plain copy: the mutation net)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="${GATE_REPO_ROOT:-$(cd "$HERE/../.." && pwd -P)}"
# shellcheck source=tests/notify-route-gates/lib-allow.sh
. "$HERE/lib-allow.sh"
# shellcheck source=tests/lib/assert.sh
. "$HERE/../lib/assert.sh"
. "$HERE/../lib/tmpdir-guard.sh"

ALLOW_REL="tests/notify-route-gates/one-notify.allow"
ALLOW="$REPO_ROOT/$ALLOW_REL"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(tg_make_tmpdir gate-one-notify "$TMP_BASE")" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

# The names are put together at run time: this file must not match its own searches.
N_FYD="FY""D"; N_WATCH="WAT""CH"; N_ANCHOR="ANCH""OR"; N_NOTIFY="NOTI""FY"; N_NOTIFY_LOWER="noti""fy"
FN="fyd_notify"
OLD_FUNCS="alert|notify_or_keep|attempt_notify|retryable_notify_rc"
DEF_RE="^[[:space:]]*(function[[:space:]]+(${FN}|${OLD_FUNCS})([[:space:]]|\\(|\\{|\$)|(${FN}|${OLD_FUNCS})[[:space:]]*\\(\\))"
FLAG_RE="${FN}[[:space:]]+[\"']?-[-A-Za-z0-9]"
# the one call shape (c2). A mention is the name at a command position: at a line start, or after ; & | ( { a backtick, $( or a quote, with keywords
# (if then do else ...), wrappers (command eval env ...) and NAME=value prefixes allowed in between; it must be followed by a space, a line end,
# a quote, ; & | ) < > a backtick or a backslash (a word in a message, `fyd_notify:` or `fyd_notify()`, is not a mention).
PRIO_WORDS="urgent|high|default|low|min"
CMD_INTRO="(^|[;&|({\`'\"]|\\$\\()[[:space:]]*((if|then|do|else|elif|while|until|!|command|builtin|eval|exec|time|env|nohup|xargs)[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*"
MENTION_RE="${CMD_INTRO}${FN}([[:space:]\"';&|)<>\`\\]|\$)"
KNOWN_IDS="def call flag shape cli env"
CALL_RE="^[[:space:]]*(if[[:space:]]+|![[:space:]]*|[|&;(]+[[:space:]]*)*(${OLD_FUNCS})([[:space:]]|\$)"
CLI_RE="^[^#]*\"\\\$${N_NOTIFY}\"|^[^#]*bash[^#]*${N_NOTIFY_LOWER}\\.sh"
ENV_RE="(^|[^A-Za-z0-9_])(${N_FYD}|${N_WATCH}|${N_ANCHOR})_${N_NOTIFY}([^A-Za-z0-9_]|\$)|(^|[^A-Za-z0-9_])${N_NOTIFY}=|\\\$\\{?${N_NOTIFY}([^A-Za-z0-9_]|\$)"
SCOPE=(scripts/ bin/ tests/ .github/ ":!$ALLOW_REL" ':!tests/notify-route-gates/no-ntfy.allow')

if [ ! -s "$ALLOW" ]; then t_fail "the allow list exists and is not empty" "$ALLOW_REL"; fi
KNOWN_IDS_RE="$(printf '%s' "$KNOWN_IDS" | tr ' ' '|')"
if [ -s "$ALLOW" ] && ! grep -vE '^[[:space:]]*(#|$)' "$ALLOW" | grep -qvE "$(printf '^(%s)\t[^\t]+\t.{4,}$' "$KNOWN_IDS_RE")"; then
  t_pass "form of one-notify.allow: only <check><TAB><file><TAB><string> lines"
else
  t_fail "form of one-notify.allow: only <check><TAB><file><TAB><string> lines" "a line has another shape (or an id outside: $KNOWN_IDS), or the file is empty"
fi

# check_hits <check id> <label> <regex> — runs the search, one count line, passes only when every hit is allowed and every pair hits.
# Leaves the hits in $T/hits-<id>.
check_hits() {
  local id="$1" label="$2" re="$3" hits
  hits="$T/hits-$id"
  if ! gate_grep_hits "$REPO_ROOT" "$hits" -E "$re" -- "${SCOPE[@]}"; then
    t_fail "($id) $label: the search ran" "git grep failed: $(head -n 2 "$hits.err" | tr '\n' ' ')"
    return 0
  fi
  report_hits "$id" "$label" "$hits"
}

# report_hits <check id> <label> <hits file> — one count line; passes only when every hit is allowed and every pair of the id hits.
report_hits() {
  local id="$1" label="$2" hits="$3" problems n_hits n_bad
  problems="$(gate_allow_check "$ALLOW" "$hits" "$id" "$KNOWN_IDS")"
  n_hits="$(grep -c . "$hits" || true)"
  n_bad="$(printf '%s' "$problems" | grep -c . || true)"
  echo "count ($id) $label: hits=${n_hits:-0} not_allowed_or_stale=${n_bad:-0}"
  if [ -z "$problems" ]; then t_pass "($id) $label"; else t_fail "($id) $label" "$(printf '%s' "$problems" | head -n 6 | tr '\n' ';')"; fi
}

# (a)+(b) the definitions
check_hits def "definitions of a notice function (fyd_notify only; the old four 0)" "$DEF_RE"
n_real="$(grep -E "^(scripts|bin)/" "$T/hits-def" 2>/dev/null | grep -cE ":[0-9]+:[[:space:]]*(function[[:space:]]+)?${FN}([[:space:]]|\\(|\\{|\$)" || true)"
n_old_any="$(grep -cE ":[0-9]+:[[:space:]]*(function[[:space:]]+)?(${OLD_FUNCS})([[:space:]]|\\(|\\{|\$)" "$T/hits-def" || true)"
t_assert_eq "(a) exactly one definition of ${FN} in scripts/ and bin/" "1" "${n_real:-x}"
t_assert_eq "(a) that one is in scripts/lib/side-effects.sh" "1" "$(grep -cE "^scripts/lib/side-effects\\.sh:[0-9]+:" "$T/hits-def" || true)"
t_assert_eq "(b) definitions of the old four anywhere: 0" "0" "${n_old_any:-x}"
echo "count (b) old four: $(for f in ${OLD_FUNCS//|/ }; do printf '%s=%s ' "$f" "$(grep -cE ":[0-9]+:[[:space:]]*(function[[:space:]]+)?${f}([[:space:]]|\\(|\\{|\$)" "$T/hits-def" || true)"; done)"
# (b2) calls of the old four
check_hits call "the old four called at a command position" "$CALL_RE"
# (c) flags
check_hits flag "a word that starts with a dash after ${FN}" "$FLAG_RE"
# (c2) the one call shape: every mention of the name that a shell can call, minus the canonical heads, minus comment lines; what is left is a hit
# shape_words: reads "path<TAB>line" pairs, joins a call's backslash-continued lines, splits the words after the name and prints the pairs
# whose call is outside the one shape: exactly 3 words, no word that hands "$@" or $* on whole, the first word a priority word or "$name"
# (not a dash word). A text that cannot be split (an open quote, an open $( ) is outside too (safe side).
SHAPE_AWK='
function words_after(t, stopq, i, n, c, w, q, d) {
  n = 0; w = ""; q = ""; d = 0; i = 1
  while (i <= length(t)) {
    c = substr(t, i, 1)
    if (d > 0) { w = w c; if (c == "(") d++; else if (c == ")") d--; i++; continue }
    if (c == "\\") { w = w substr(t, i, 2); i += 2; continue }
    if (q != "") { w = w c; if (c == q) q = ""; else if (q == "\"" && substr(t, i, 2) == "$(") { w = w "("; d = 1; i++ } ; i++; continue }
    if (c == stopq) break
    if (c == "\"" || c == "'\''") { q = c; w = w c; i++; continue }
    if (substr(t, i, 2) == "$(") { w = w "$("; d = 1; i += 2; continue }
    if (c ~ /[[:space:]]/) { if (w != "") { W[++n] = w; w = "" }; i++; continue }
    if (c ~ /[;|&)<>`]/) { if (w ~ /^[0-9]+$/ && (c == ">" || c == "<")) w = ""; break }
    w = w c; i++
  }
  if (q != "" || d > 0) return -1
  if (w != "") W[++n] = w
  return n
}
function outside(t, stopq, n, k) {
  delete W; n = words_after(t, stopq)
  if (n != 3) return 1
  for (k = 1; k <= 3; k++) if (W[k] ~ /\$(\{)?[@*]/) return 1
  if (W[1] ~ /^["'\'']?-/) return 1
  if (W[1] ~ "^(" prio ")$") return 0
  if (W[1] ~ /^"?\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"?$/) return 0
  return 1
}
{
  path = $1; ln = $2; file = root "/" path; t = ""; k = 0
  while ((getline L < file) > 0) { k++; if (k < ln) continue; if (t == "") t = L; else t = t " " L; if (L !~ /\\$/) break; sub(/\\$/, "", t) }
  close(file)
  if (t == "") { print path "\t" ln; next }
  # every mention on the (joined) line is checked, not only the first
  bad = 0; seen = 0; pre = ""; r = t
  while ((p = match(r, "(^|[^A-Za-z0-9_])" fn "([^A-Za-z0-9_]|$)")) > 0) {
    seen++
    if (substr(r, p, 1) != substr(fn, 1, 1)) p++
    pre = pre substr(r, 1, p - 1); rest = substr(r, p + length(fn))
    # a call inside a quoted text (bash -c '...'): the words end at that quote
    stopq = ""; sq = pre; dq = pre
    if (gsub(/'\''/, "", sq) % 2 == 1) stopq = "'\''"; else if (gsub(/"/, "", dq) % 2 == 1) stopq = "\""
    if (outside(rest, stopq)) bad = 1
    pre = pre fn; r = rest
  }
  if (seen == 0 || bad) print path "\t" ln
}'
check_shape() {
  local id=shape label="a call of ${FN} that is not <priority> <title> <body>" all="$T/hits-shape-all" hits="$T/hits-shape"
  if ! gate_grep_hits "$REPO_ROOT" "$all" -E "$MENTION_RE" -- "${SCOPE[@]}"; then
    t_fail "($id) $label: the search ran" "git grep failed: $(head -n 2 "$all.err" | tr '\n' ' ')"
    return 0
  fi
  # comment lines are not calls; every other mention is split into words and checked
  grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' "$all" | awk -F: '{ print $1 "\t" $2 }' > "$T/shape-pairs" || true
  awk -F'\t' -v root="$REPO_ROOT" -v fn="$FN" -v prio="$PRIO_WORDS" "$SHAPE_AWK" "$T/shape-pairs" > "$T/shape-out" || { t_fail "($id) $label: the filter ran"; return 0; }
  awk -F'\t' 'NR == FNR { k[$1 ":" $2 ":"] = 1; next } { split($0, a, ":"); if ((a[1] ":" a[2] ":") in k) print }' "$T/shape-out" "$all" > "$hits" || { t_fail "($id) $label: the filter ran"; return 0; }
  report_hits "$id" "$label" "$hits"
}
check_shape
# (d) CLI
check_hits cli "a sender CLI run directly" "$CLI_RE"
# (e) the delegate env
check_hits env "the delegate env names read or written" "$ENV_RE"

# (f) arguments: 2 and 4 end 64 (live and dry); 3 in dry ends 0
SE_LIB="$REPO_ROOT/scripts/lib/side-effects.sh"
if [ ! -r "$SE_LIB" ]; then
  t_fail "(f) scripts/lib/side-effects.sh is readable"
else
  # run_fn <live 0|1> <args...> -> "rc|lost_count"; a clean environment, no curl in PATH, no conf, no spool: nothing can be sent
  run_fn() {
    local live="$1"; shift
    local live_env=()
    [ "$live" = 1 ] && live_env=(FY_LIVE=1)
    env -i PATH="/usr/bin:/bin" HOME="$T" TMPDIR="$T" ${live_env[@]+"${live_env[@]}"} FYD_NOTIFY_CONF_DIR="$T/no-conf" FYD_NOTIFY_SPOOL_DIR="$T/no-spool" \
      bash -c '. "$1"; shift; '"$FN"' "$@" 2>/dev/null; rc=$?; echo "$rc|${FYD_NOTIFY_LOST_COUNT:-0}"' _ "$SE_LIB" "$@" 2>/dev/null | tail -n 1
  }
  USAGE_RC="$(env -i PATH=/usr/bin:/bin bash -c '. "$1"; echo "$FYD_USAGE_RC"' _ "$SE_LIB" 2>/dev/null | tail -n 1)"
  t_assert_eq "(f) the library's usage number is 64" "64" "$USAGE_RC"
  t_assert_eq "(f) dry: 2 arguments -> 64, counted lost" "64|1" "$(run_fn 0 high title)"
  t_assert_eq "(f) dry: 4 arguments -> 64, counted lost" "64|1" "$(run_fn 0 high title body extra)"
  t_assert_eq "(f) dry: 0 arguments -> 64" "64|1" "$(run_fn 0)"
  t_assert_eq "(f) dry: 3 arguments -> 0, nothing lost" "0|0" "$(run_fn 0 high title body)"
  t_assert_eq "(f) live: 2 arguments -> 64 (nothing is sent)" "64|1" "$(run_fn 1 high title)"
  t_assert_eq "(f) live: 4 arguments -> 64 (nothing is sent)" "64|1" "$(run_fn 1 high title body extra)"
fi

t_summary one-notify-function
