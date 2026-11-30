# shellcheck shell=bash
# tests/notify-route-gates/lib-allow.sh — the one matcher the two gates use (sourced, not executed).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Reads files; writes nothing.
#
# An allow file is a list of pairs, one per line:  <file path><TAB><fixed string>   ('#' lines and blank lines are comments).
# A hit (one line of `git grep -n` output: path:line:text) is allowed only when the SAME file has a pair whose fixed
# string is contained in that hit's text. There is no whole-file allowance (no globs, no directories, no empty string).
# With a <check id> (the third argument) the pairs have three columns, <check id><TAB><file path><TAB><fixed string>, and a
# check sees only the pairs of its own id (one file serves several checks of one gate). The 4th argument is then required: the list of
# every check id of the gate (space separated); a three-column line whose id is not in that list is a BADALLOW (a mistyped id is
# not read past in silence) and an empty list is UNREADABLE (safe side).
# Both directions fail (safe side): a hit that no pair covers, and a pair that covers no hit (an old allowance is not kept).
#
# gate_allow_check <allow file> <hits file> [<check id> <known check ids>]
#   stdout: one line per problem — "UNALLOWED <path>:<line>" | "STALE <path> <string>" | "BADALLOW line <n>" | "UNREADABLE <which>"
#   return: 0 = no problem at all, 1 = at least one problem line
gate_allow_check() {
  local allow_file="$1" hits_file="$2" check_id="${3:-}" known_ids="${4:-}" problems
  if [ ! -r "$allow_file" ] || [ ! -s "$allow_file" ]; then echo "UNREADABLE allow file"; return 1; fi
  if [ ! -r "$hits_file" ]; then echo "UNREADABLE hits file"; return 1; fi
  if [ -n "$check_id" ] && { [ -z "$known_ids" ] || [[ " $known_ids " != *" $check_id "* ]]; }; then echo "UNREADABLE known check ids"; return 1; fi
  problems="$(awk -v chk="$check_id" -v known=" $known_ids " '
    FILENAME == ARGV[1] {
      if ($0 ~ /^[[:space:]]*(#|$)/) next
      n = split($0, f, "\t")
      if (chk != "") { if (n == 3 && index(known, " " f[1] " ") == 0) { print "BADALLOW line " FNR; next } if (n == 3 && f[1] != chk) next; for (j = 1; j < n; j++) f[j] = f[j + 1]; n-- ; if (n != 2) { print "BADALLOW line " FNR; next } }
      if (n != 2 || f[1] == "" || length(f[2]) < 4 || f[1] ~ /[*?\[\]]/ || f[1] ~ /\/$/ || f[1] ~ /^[[:space:]]/) { print "BADALLOW line " FNR; next }
      entries++; ap[entries] = f[1]; as[entries] = f[2]; next
    }
    {
      p1 = index($0, ":")
      if (p1 == 0) { print "UNALLOWED " substr($0, 1, 80); next }
      path = substr($0, 1, p1 - 1); rest = substr($0, p1 + 1)
      p2 = index(rest, ":")
      if (p2 == 0) { print "UNALLOWED " path; next }
      lineno = substr(rest, 1, p2 - 1); text = substr(rest, p2 + 1)
      covered = 0
      for (i = 1; i <= entries; i++) if (ap[i] == path && index(text, as[i]) > 0) { covered = 1; used[i] = 1 }
      if (!covered) print "UNALLOWED " path ":" lineno
    }
    END {
      for (i = 1; i <= entries; i++) if (!used[i]) print "STALE " ap[i] " " as[i]
    }' "$allow_file" "$hits_file")" || { echo "UNREADABLE awk failed"; return 1; }
  if [ -n "$problems" ]; then printf '%s\n' "$problems"; return 1; fi
  return 0
}

# gate_grep_hits <repo root> <out file> <git grep args...> — `git grep -n` over the files in the work dir (a plain copy
# with no .git works too: --no-index), ignored files skipped. rc 0 = ran (hits or none), 1 = git grep could not run.
gate_grep_hits() {
  local root="$1" out="$2" rc=0
  shift 2
  ( cd "$root" && git grep --no-index --exclude-standard -n -I "$@" ) > "$out" 2> "$out.err" || rc=$?
  [ "$rc" -le 1 ] || return 1
  return 0
}
