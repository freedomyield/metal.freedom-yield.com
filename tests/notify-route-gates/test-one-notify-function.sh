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
#        fyd_notify <priority word | "$name"> <title> ... ; anything else is a hit: "$@" and $* handed on whole, a dash word in quotes,
#        a missing title, a priority that is not one of the five words. The shape is closed (one form passes, all else fails), not a list of bad forms.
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

ALLOW_REL="tests/notify-route-gates/one-notify.allow"
ALLOW="$REPO_ROOT/$ALLOW_REL"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
T="$(mktemp -d "$TMP_BASE/gate-one-notify.XXXXXX")" || { echo "FAIL  no temp dir"; exit 1; }
trap 'rm -rf "${T:?}"' EXIT

# The names are put together at run time: this file must not match its own searches.
N_FYD="FY""D"; N_WATCH="WAT""CH"; N_ANCHOR="ANCH""OR"; N_NOTIFY="NOTI""FY"; N_NOTIFY_LOWER="noti""fy"
FN="fyd_notify"
OLD_FUNCS="alert|notify_or_keep|attempt_notify|retryable_notify_rc"
DEF_RE="^[[:space:]]*(function[[:space:]]+(${FN}|${OLD_FUNCS})([[:space:]]|\\(|\\{|\$)|(${FN}|${OLD_FUNCS})[[:space:]]*\\(\\))"
FLAG_RE="${FN}[[:space:]]+[\"']?-[-A-Za-z0-9]"
# the one call shape (c2). A mention is the name at a command position: at a line start, or after ; & | ( { a backtick, $( or a quote, with keywords
# (if then do else ...), wrappers (command eval env ...) and NAME=value prefixes allowed in between; it must be followed by a space, a line end,
# a quote, ; & | ) < > or a backtick (a word in a message, `fyd_notify:` or `fyd_notify()`, is not a mention). A canonical head is the name, a priority
# word or "$name", a space and the first character of the title; every canonical head is cut out of the line and a line that still holds a mention is a hit.
PRIO_WORDS="urgent|high|default|low|min"
CMD_INTRO="(^|[;&|({\`'\"]|\\$\\()[[:space:]]*((if|then|do|else|elif|while|until|!|command|builtin|eval|exec|time|env|nohup|xargs)[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*"
MENTION_RE="${CMD_INTRO}${FN}([[:space:]\"';&|)<>\`]|\$)"
CANON_HEAD_RE="(^|[^A-Za-z0-9_])${FN}[[:space:]]+(${PRIO_WORDS}|\"?\\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?\"?)[[:space:]]+[^[:space:]]"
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
check_shape() {
  local id=shape label="a call of ${FN} that is not <priority> <title> ..." all="$T/hits-shape-all" hits="$T/hits-shape" keep
  if ! gate_grep_hits "$REPO_ROOT" "$all" -E "$MENTION_RE" -- "${SCOPE[@]}"; then
    t_fail "($id) $label: the search ran" "git grep failed: $(head -n 2 "$all.err" | tr '\n' ' ')"
    return 0
  fi
  # the text part of each line (after path:line:), comment lines emptied, canonical heads cut out; a line that still names the function is a hit
  cut -d: -f3- "$all" | sed -E -e 's/^[[:space:]]*#.*$//' -e "s/${CANON_HEAD_RE}/\\1/g" > "$T/shape-text" || { t_fail "($id) $label: the filter ran"; return 0; }
  grep -nE "$MENTION_RE" "$T/shape-text" | cut -d: -f1 > "$T/shape-keep" || true
  keep="$T/shape-keep"
  awk 'NR == FNR { k[$1] = 1; next } (FNR in k)' "$keep" "$all" > "$hits" || { t_fail "($id) $label: the filter ran"; return 0; }
  if [ "$(wc -l < "$all" | tr -d ' ')" != "$(wc -l < "$T/shape-text" | tr -d ' ')" ]; then t_fail "($id) $label: the filter kept every line"; return 0; fi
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
