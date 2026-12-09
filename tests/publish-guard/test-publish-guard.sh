#!/usr/bin/env bash
# test-publish-guard.sh — regression suite for scripts/publish-guard.sh
# (host-identifier + operator-PII publish guard).
#
# SAFETY: this test never embeds any real forbidden value (host IP, handle,
# real name, company, phone, personal email). It uses:
#   - benign words/CJK via FYD_PUBLISH_WORD_HASHES / FYD_PUBLISH_CJK_HASHES
#     set to the hash of a throwaway test token computed at runtime;
#   - public IPs / phones / emails ASSEMBLED from parts at runtime, so no
#     flaggable literal ever appears in this tracked file;
#   - FYD_PUBLISH_DENYLIST=/dev/null so the machine's real denylist is not read
#     (denylist behaviour is exercised separately with a temp file).
#
# Usage:  bash tests/publish-guard/test-publish-guard.sh
# Exit:   0 all pass / 1 any fail

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
GUARD="${FYD_PUBLISH_GUARD_UNDER_TEST:-${REPO_ROOT}/scripts/publish-guard.sh}"   # the override lets mutants-publish-guard.sh test a broken copy

if [ ! -x "$GUARD" ]; then
	echo "FATAL: publish-guard not executable at $GUARD" >&2
	exit 1
fi

# Run from the repo under test. The guard derives its own REPO_ROOT from the
# CWD (`git rev-parse --show-toplevel`, falling back to `pwd`), so the caller's
# directory silently decided the outcome of the Write/Edit assertions: launched
# from an unrelated directory -- or from one that is not a git repository at
# all, such as a scratch dir -- four expected-block cases returned rc=0 and so
# "passed" without testing anything. Assertions that genuinely care about the
# CWD set it explicitly through run_json_cwd instead.
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 1; }

# Isolate from the machine's real denylist.
export FYD_PUBLISH_DENYLIST=/dev/null

# Benign forbidden tokens (never the real ones).
TEST_WORD="zzguardtestzz"
TEST_WORD_HASH="$(printf '%s' "$TEST_WORD" | perl -MDigest::SHA=sha256_hex -0777 -ne 'print sha256_hex(lc $_)')"
export FYD_PUBLISH_WORD_HASHES="$TEST_WORD_HASH"
TEST_CJK="偽データ標本"
TEST_CJK_HASH="$(printf '%s' "$TEST_CJK" | perl -MDigest::SHA=sha256_hex -0777 -ne 'print sha256_hex($_)')"
export FYD_PUBLISH_CJK_HASHES="$TEST_CJK_HASH"

# Values assembled at runtime (no literal in this file).
PUB_IP="$(printf '%d.%d.%d.%d' 8 8 8 8)"
PUB_IP2="$(printf '%d.%d.%d.%d' 1 1 1 1)"
PUB_IP6="$(printf '%s:%s:%s::%s' 2606 4700 4700 1111)"
PUB_IP6_2="$(printf '%s:%s:%s:%s:%s:%s:%s:%s' 2607 f8b0 4004 c07 0 0 0 64)"
PUB_IP6_3="$(printf '%s::%s' 2000 1)"
PUB_IP6_4="$(printf '%s:%s::%s' 2620 fe fe)"
FAKE_PHONE="$(printf '090%s' 12345678)"
FAKE_PHONE_H="$(printf '090-%s-%s' 1234 5678)"
FAKE_EMAIL="$(printf 'user@%s' badactor.io)"
# The literal bypass-flag text, assembled at runtime so this tracked test
# file never contains the raw flag string (which would itself trip the
# Bash-tool PreToolUse hook when *this file* is committed/edited by an
# agent session with that hook wired in -- see round-2 review notes).
NOVERIFY_FLAG="$(printf -- '--no-ver%s' ify)"
# ntfy topic (fake, random-looking hex), assembled at runtime so this tracked
# file never contains a topic-shaped literal itself.
FAKE_TOPIC="$(printf 'fy-metal-%s%s' 0123456789abcdef 0123456789abcdef)"
FAKE_TOPIC_UP="$(printf 'FY-METAL-%s%s' 0123456789ABCDEF 0123456789ABCDEF)"
FAKE_TOPIC_SHORT="$(printf 'fy-metal-%s' 0123456789abcdef)"
DASH_N="$(printf -- '-%s' n)"

PASS=0
FAIL=0
SKIP=0

run_text() {
	local name="$1" exp="$2" flag="$3" text="$4" rc
	printf '%s' "$text" | bash "$GUARD" $flag >/dev/null 2>&1
	rc=$?
	if [ "$rc" -eq "$exp" ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$name" "$rc" "$exp" >&2; FAIL=$((FAIL+1)); fi
}
run_json() {
	local name="$1" exp="$2" json="$3" rc
	# An empty payload is never a legitimate case: it means the jq that was
	# supposed to build it failed (e.g. the macOS /bin/bash 3.2 nested-quote
	# quirk noted below), and the guard would then exit 0 on empty stdin --
	# turning a broken assertion into a silent PASS for every expected-0 case.
	if [ -z "$json" ]; then
		printf 'FAIL  %-62s (empty JSON payload: the case never ran)\n' "$name" >&2
		FAIL=$((FAIL+1)); return
	fi
	printf '%s' "$json" | bash "$GUARD" >/dev/null 2>&1
	rc=$?
	if [ "$rc" -eq "$exp" ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$name" "$rc" "$exp" >&2; FAIL=$((FAIL+1)); fi
}

echo "== IP =="
run_text "clean prose -> allow"                    0 --text "the validator is healthy"
run_text "public IPv4 -> block"                    1 --text "host ${PUB_IP}:9651"
run_text "public IPv4 (second, assembled) -> block" 1 --text "dns ${PUB_IP2}"
run_text "RFC5737 doc IP -> allow"                 0 --text "example 203.0.113.10"
run_text "private 10/8 -> allow"                   0 --text "internal 10.1.2.3"
run_text "private 192.168 -> allow"                0 --text "lan 192.168.1.1"
run_text "loopback -> allow"                       0 --text "bind 127.0.0.1"
run_text "octet >255 not an IP -> allow"           0 --text "ver 300.1.2.3"
run_text "block-height number -> allow"            0 --text "block 393061488 height"

echo "== IPv6 =="
run_text "public IPv6 (assembled) -> block"         1 --text "host ${PUB_IP6} up"
run_text "public IPv6 uncompressed (assembled) -> block" 1 --text "addr ${PUB_IP6_2} up"
run_text "doc 2001:db8::/32 -> allow"               0 --text "example 2001:db8::1"
run_text "link-local fe80::/10 -> allow"            0 --text "iface fe80::1"
run_text "loopback ::1 -> allow"                    0 --text "bind ::1"
run_text "unique-local fc00::/7 -> allow"           0 --text "internal fc00::1"
run_text "multicast ff00::/8 -> allow"              0 --text "mcast ff02::1"
run_text "MAC address (not IPv6) -> allow"          0 --text "mac 00:1a:2b:3c:4d:5e"
run_text "time-like colon string -> allow"          0 --text "at 14:32:10 today"
run_text "diff: added public IPv6 -> block"         1 --diff "$(printf '+++ b/x.md\n+host %s\n ctx' "$PUB_IP6")"
run_text "public IPv6 (assembled, reviewer-tested case A) -> block" 1 --text "host ${PUB_IP6_3} up"
run_text "public IPv6 (assembled, reviewer-tested case B, Quad9) -> block" 1 --text "host ${PUB_IP6_4} up"

echo "== IPv6 false-positive: CSS/code '::' syntax (not an address) =="
# Real-world regression (2026-08-05/06): these all false-positived as
# "public-IPv6 literal" before the minimum-specificity fix, because a single
# hex-looking char/word adjacent to "::" is syntactically valid (if absurdly
# minimal) compressed IPv6 shorthand.
#
# NOTE (round-2 review, I3): ".foo::before" / ".foo::after" do NOT exercise
# the regex at all (the 'o' immediately before "::" is not a hex character,
# so no candidate address is even matched) -- they passed vacuously
# regardless of any gate logic and gave false confidence. Replaced with the
# ACTUAL selectors found in public/styles.css, where the preceding character
# genuinely is hex (h3::before's "3", "-badge::before"'s "e", etc.) and the
# regex genuinely matches a candidate that the gate must then correctly
# exclude.
run_text "CSS pseudo-element (reported repro, pre::-webkit-scrollbar) -> allow" 0 --text "pre::-webkit-scrollbar { display:none }"
run_text "real selector public/styles.css: h3::before -> allow"  0 --text ".footer-brand h3::before { content:'' }"
run_text "real selector public/styles.css: .status-badge::before -> allow" 0 --text ".status-badge::before { content:'' }"
run_text "real selector public/styles.css: .commitment-card::before -> allow" 0 --text ".commitment-card::before { content:'' }"
run_text "real selector public/styles.css: td::before -> allow"  0 --text ".evidence-table tbody td::before { content:'' }"
run_text "real selector public/styles.css: .nav-dropdown-toggle::before -> allow" 0 --text ".nav-dropdown > .nav-dropdown-toggle::before { content:'' }"
run_text "C++ namespace std::vector -> allow"      0 --text "std::vector<int> v;"
run_text "namespace Foo::Bar -> allow"             0 --text "Foo::Bar::method()"
run_text "generic a::b code -> allow"              0 --text "let x = a::b;"
run_text "mutation-guard: real IPv6 amid CSS '::' syntax -> still block" 1 --text "selector::before { content:'host ${PUB_IP6}' }"

echo "== phone =="
run_text "JP mobile (no sep) -> block"             1 --text "call ${FAKE_PHONE} now"
run_text "JP mobile (hyphen) -> block"             1 --text "tel ${FAKE_PHONE_H}"
run_text "9-digit non-phone -> allow"              0 --text "id 123456789 ok"

echo "== email =="
run_text "non-allowlisted email -> block"          1 --text "reply ${FAKE_EMAIL}"
run_text "public contact email -> allow"           0 --text "contact info@metal.freedom-yield.com"
run_text "anthropic trailer email -> allow"        0 --text "Co-Authored-By: X <noreply@anthropic.com>"
run_text "example.com email -> allow"              0 --text "demo user@example.com"
run_text "reserved-TLD .invalid email -> allow"    0 --text "ph x@host.invalid"
run_text "reserved-TLD .local email -> allow"      0 --text "mdns box@printer.local"

echo "== ntfy topic =="
run_text "ntfy topic literal -> block"              1 --text "NTFY_TOPIC=${FAKE_TOPIC}"
run_text "ntfy topic in URL -> block"               1 --text "curl https://ntfy.example.org/${FAKE_TOPIC}"
run_text "ntfy topic uppercase -> block"            1 --text "topic ${FAKE_TOPIC_UP}"
run_text "ntfy topic in --diff mode -> block"       1 --diff "$(printf '+++ b/x\n+topic=%s\n' "$FAKE_TOPIC")"
run_text "topic prefix with short hex -> allow"     0 --text "example ${FAKE_TOPIC_SHORT}"
# Boundaries (intended: a 32-hex run glued to more alphanumerics is not a topic).
run_text "topic glued to a leading letter -> allow"  0 --text "x${FAKE_TOPIC}"
run_text "topic followed by a 33rd hex -> allow"     0 --text "${FAKE_TOPIC}a"
run_text "fy-metal- + 32 non-hex -> allow"           0 --text "$(printf 'fy-metal-%s%s' ghijklmnopqrstuv ghijklmnopqrstuv)"
run_text "topic in quotes -> block"                  1 --text "t=\"${FAKE_TOPIC}\""
run_text "topic placeholder -> allow"               0 --text "NTFY_TOPIC=fy-metal-<random-hex>"

echo "== forbidden word (hash) =="
run_text "forbidden word -> block"                 1 --text "signed by ${TEST_WORD} today"
run_text "forbidden word case-insensitive -> block" 1 --text "ZZGUARDTESTZZ"
run_text "benign word -> allow"                    0 --text "operator placeholder handle"

# The two rehearsal-anchor names live in the guard's DEFAULT table only as
# sha256(lowercase word) -- this file never holds the words. The default value
# is read straight from the guard file under test (the suite itself overrides
# FYD_PUBLISH_WORD_HASHES above), and the hash-match mechanism is the benign
# test word above. A copy of the guard without one of these hashes fails here.
GUARD_DEFAULT_WORD_HASHES="$(sed -n 's/^WORD_HASHES="\${FYD_PUBLISH_WORD_HASHES:-\([0-9a-f,]*\)}"$/\1/p' "$GUARD")"
REHEARSAL_HASH_1="4d152202c32e7468c36b81247a172f5689f7d13bbe90b5c45a4372f9d61b2de6"
REHEARSAL_HASH_2="aa4f98a4484d1bffd6f11b2b5c9eafe3ddd86da94eabffeb328b01dc641acbdb"
assert_default_has_hash() {
	local name="$1" hash="$2" n
	n="$(printf '%s' "$GUARD_DEFAULT_WORD_HASHES" | tr ',' '\n' | grep -cx "$hash")"
	if [ "$n" -eq 1 ]; then printf 'PASS  %-62s\n' "$name"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (found %s times in the default table)\n' "$name" "$n" >&2; FAIL=$((FAIL+1)); fi
}
assert_default_has_hash "WORD-REHEARSAL-1 default table holds the rehearsal account hash" "$REHEARSAL_HASH_1"
assert_default_has_hash "WORD-REHEARSAL-2 default table holds the rehearsal sink hash"    "$REHEARSAL_HASH_2"
WORD_DEFAULT_COUNT="$(printf '%s' "$GUARD_DEFAULT_WORD_HASHES" | tr ',' '\n' | grep -cE '^[0-9a-f]{64}$')"
if [ "$WORD_DEFAULT_COUNT" -eq 7 ]; then printf 'PASS  %-62s\n' "WORD-REHEARSAL-3 default table is the 5 earlier + 2 rehearsal hashes"; PASS=$((PASS+1))
else printf 'FAIL  %-62s (%s entries)\n' "WORD-REHEARSAL-3 default table is the 5 earlier + 2 rehearsal hashes" "$WORD_DEFAULT_COUNT" >&2; FAIL=$((FAIL+1)); fi
# The table mechanism itself: a hash in the env table blocks the word in --text,
# --diff, and a Write body -- the same path the default table feeds.
run_text "WORD-REHEARSAL-4 hash-listed word in --diff -> block" 1 --diff "$(printf '+++ b/x.md\n+signed by %s\n ctx' "$TEST_WORD")"
run_json "WORD-REHEARSAL-5 hash-listed word in a Write body -> block" 2 "$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s/x.md","content":"by %s"}}' "$REPO_ROOT" "$TEST_WORD")"

echo "== forbidden CJK (hash) =="
run_text "forbidden CJK standalone -> block"       1 --text "$TEST_CJK"
run_text "benign CJK -> allow"                     0 --text "正常稼働中です"

echo "== diff mode =="
run_text "diff: added public IP -> block"          1 --diff "$(printf '+++ b/x.md\n+host %s\n ctx' "$PUB_IP")"
run_text "diff: removed-only public IP -> allow"   0 --diff "$(printf -- '--- a/x\n-old %s\n+clean' "$PUB_IP")"

echo "== Bash hook-bypass =="
run_json "git commit --no-verify -> block"         2 "$(jq -nc --arg c 'git commit -m x --no-verify' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "git push -n -> block"                    2 "$(jq -nc --arg c 'git push origin main -n' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "normal git commit -> allow"              0 "$(jq -nc --arg c 'git commit -m x' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "unrelated command -> allow"              0 "$(jq -nc --arg c 'ls -la' '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass false-positive: '-n' inside message prose (not a flag) =="
# Real-world regression (2026-08-05/06): a commit message that merely mentions
# the literal text "bash -n" (e.g. documenting a syntax-check step) was
# refused as if -n/--no-verify had been passed as an actual flag.
run_json "msg mentions 'bash -n' (double-quoted) -> allow" 0 "$(jq -nc --arg c 'git commit -m "docs: mention bash -n check"' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "msg mentions 'bash -n' (single-quoted) -> allow" 0 "$(jq -nc --arg c "git commit -m 'bash -n check'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "msg mentions 'bash -n' (escaped double-quote) -> allow" 0 "$(jq -nc --arg c 'git commit -m "she said \"bash -n\" then"' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "unrelated -n from a different subcommand's own flag -> allow" 0 "$(jq -nc --arg c 'git log --oneline -n 5' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "empty command -> allow"                  0 "$(jq -nc --arg c '' '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass mutation-guard: real flag still caught (incl. hidden in quotes) =="
run_json "mutation-guard: --no-verify hidden inside quotes (evasion attempt) -> block" 2 "$(jq -nc --arg c 'git commit -m x "--no-verify"' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "mutation-guard: -n hidden inside single quotes (evasion attempt) -> block" 2 "$(jq -nc --arg c "git push origin main '-n'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "mutation-guard: msg mentions -n AND a real -n flag is also present -> block" 2 "$(jq -nc --arg c 'git commit -m "used bash -n earlier" -n' '{tool_name:"Bash",tool_input:{command:$c}}')"
# (assigned to a var first, not inlined: an odd embedded-quote count inline
# as a positional arg trips a macOS /bin/bash 3.2 command-substitution
# parsing quirk unrelated to publish-guard.sh; assignment form is unaffected)
UNBAL_JSON="$(jq -nc --arg c 'git commit -m "unterminated --no-verify' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "mutation-guard: unbalanced quote -> fail-closed fallback still blocks" 2 "$UNBAL_JSON"

echo "== Bash hook-bypass C1: six real, verified evasion forms must still BLOCK =="
# Round-2 review (2026-08-06): a prior fix (Text::ParseWords tokenization)
# eliminated the false positive above but opened six REAL, verified
# hook-bypass forms -- confirmed with actual hook execution in a throwaway
# repo (git's own pre-commit hook genuinely did not fire for any of these;
# see round-2 report for the transcript). A real shell expands every one of
# these to the literal flag at execution time; a static tokenizer resolves
# none of them. The fix reverted to a blind substring scan (which does not
# need to resolve any of this) plus narrow value-stripping for message
# options only.
run_json "C1-1 ANSI-C quoting \$'--no-verify' -> block" 2 \
	"$(jq -nc --arg c "git commit -m x \$'${NOVERIFY_FLAG}'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "C1-2 variable indirection F=--no-verify; ... \$F -> block" 2 \
	"$(jq -nc --arg c "F=${NOVERIFY_FLAG}; git commit -m x \$F" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "C1-3 command substitution \$(echo --no-verify) -> block" 2 \
	"$(jq -nc --arg c "git commit -m x \$(echo ${NOVERIFY_FLAG})" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "C1-4 backtick \`echo --no-verify\` -> block" 2 \
	"$(jq -nc --arg c "git commit -m x \`echo ${NOVERIFY_FLAG}\`" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "C1-5 parameter expansion default \${Q:---no-verify} -> block" 2 \
	"$(jq -nc --arg c "git commit -m x \${Q:-${NOVERIFY_FLAG}}" '{tool_name:"Bash",tool_input:{command:$c}}')"
LINECONT_CMD="$(printf 'git commit -m x \\\n%s' "$NOVERIFY_FLAG")"
run_json "C1-6 backslash-newline line continuation -> block" 2 \
	"$(jq -nc --arg c "$LINECONT_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass N1: value-stripper must not eat a real flag after an arbitrary -m/-F/-c/-C/-t-ending token ==="
# Round-3 review (2026-08-06): the round-2 stripper excluded only "preceded
# by another dash" (?<!-), not a full left word-boundary. Any token ending
# in -m/-F/-c/-C/-t (e.g. "file-c", "foo-m", "A-F") misparsed as a real
# short flag, and the value branch then ate the NEXT, genuine token as its
# bogus "value" -- silently swallowing a real --no-verify/-n sitting right
# after it. Confirmed with real hook execution: git COMMITTED and the real
# pre-commit hook was SKIPPED for every one of these before the fix.
run_json "N1-1 file-c eats a real --no-verify -> block" 2 \
	"$(jq -nc --arg c "git commit -m x file-c ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N1-2 foo-m eats a real --no-verify -> block" 2 \
	"$(jq -nc --arg c "git commit -m x foo-m ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N1-3 pre-t eats a real --no-verify -> block" 2 \
	"$(jq -nc --arg c "git commit -m x pre-t ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N1-4 A-F eats a real --no-verify -> block" 2 \
	"$(jq -nc --arg c "git commit -m x A-F ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N1-5 A-C eats a real --no-verify -> block" 2 \
	"$(jq -nc --arg c "git commit -m x A-C ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N1-6 file-c eats a real -n -> block" 2 \
	"$(jq -nc --arg c "git commit -m x file-c ${DASH_N}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N1-7 file-c eats a quoted --no-verify -> block" 2 \
	"$(jq -nc --arg c "git commit -m x file-c \"${NOVERIFY_FLAG}\"" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass N2: bundled short options (-am/-sm/-qm) must still strip the message value ==="
# Round-3 review (2026-08-06): the round-2 stripper only recognized a bare
# -m, not -m bundled with another boolean short flag in the same token
# (e.g. "-am" = -a + -m). "git commit -am \"...\"" is one of the single most
# common invocations, so the ORIGINALLY reported false-positive class (a
# message mentioning "bash -n") was reintroduced under this form, and the
# round-2 -n boundary widening made it worse (a bare -n followed only by
# the messages own closing quote, no space, newly matched too). Fixed by
# recognizing bundled forms (-[A-Za-z]*[mFcCt]) and narrowing the -n
# boundary back down (see gap-closure section above).
run_json "N2-1 -am bundled -> allow" 0 \
	"$(jq -nc --arg c "git commit -am \"docs: mention bash ${DASH_N} check\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N2-2 -sm bundled -> allow" 0 \
	"$(jq -nc --arg c "git commit -sm \"docs: mention bash ${DASH_N} check\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N2-3 -qm bundled -> allow" 0 \
	"$(jq -nc --arg c "git commit -qm \"docs: mention bash ${DASH_N} check\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N2-4 -am bundled, single-quoted message -> allow" 0 \
	"$(jq -nc --arg c "git commit -am 'bash ${DASH_N} check'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N2-5 -am bundled, -n at the very end of the message -> allow" 0 \
	"$(jq -nc --arg c "git commit -am \"docs mention bash ${DASH_N}\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N2-6 --amend -am bundled -> allow" 0 \
	"$(jq -nc --arg c "git commit --amend -am \"docs: mention bash ${DASH_N} check\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "N2-7 -am bundled, -n mid-message -> allow" 0 \
	"$(jq -nc --arg c "git commit -am \"first ${DASH_N} second\"" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass gap closure: a lone -n fully wrapped in matching quotes -> block =="
# Round-3 (2026-08-06): the -n boundary went through two shapes. Round 2
# widened it to "any adjacent quote counts as a boundary", which itself
# reintroduced a false positive (see N2 below: an unstripped messages own
# closing quote, sitting right after "-n" deep in prose, satisfied it).
# Round 3 narrowed it back to whitespace/start/end PLUS two explicit
# alternatives for a lone -n wrapped in a MATCHED quote pair ('-n' / "-n"
# as a whole standalone token) -- precise enough to still catch this
# deliberate-quoting case without the prose false positive.
run_json "-n hidden in single quotes -> block"     2 "$(jq -nc --arg c "git push origin main '${DASH_N}'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "-n hidden in double quotes -> block"     2 "$(jq -nc --arg c "git push origin main \"${DASH_N}\"" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass value-stripping precision (regression guards for the stripper itself) =="
# These caught real bugs in earlier drafts of the value-stripping regex:
# (a) "--message" contains the substring "-m", which without a (?<!-)
#     lookbehind got misidentified as a bare short "-m" flag; (b) splitting
#     the stripping into separate sequential passes let an already-bare flag
#     get re-matched by a later pass, swallowing an unrelated SUBSEQUENT
#     flag as if it were that flag's "value".
run_json "long --message= form, real -n flag follows -> block" 2 \
	"$(jq -nc --arg c "git commit --message=\"text with ${DASH_N} inside\" ${DASH_N}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "attached -mVALUE (no space), real flag follows -> block" 2 \
	"$(jq -nc --arg c "git commit -mx ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "attached -m\"quoted value\", real flag follows -> block" 2 \
	"$(jq -nc --arg c "git commit -m\"prose bash ${DASH_N}\" ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "-F value, real -n flag follows -> block" 2 \
	"$(jq -nc --arg c "git commit -F somefile.txt ${DASH_N}" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass sanity: widened -n boundary must not false-positive on ordinary hyphenated text =="
run_json "sanity: -n1 attached (not a bare -n token) -> allow" 0 "$(jq -nc --arg c 'git status -n1' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "sanity: -n substring inside an ordinary word -> allow" 0 "$(jq -nc --arg c 'echo hyphenated-nomenclature-here' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "sanity: hyphenated filename positional arg -> allow" 0 "$(jq -nc --arg c 'git commit -m x path/to/co-narrator-file.txt' '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass I1: perl unavailable/misbehaving must still fail-closed (never silently allow) =="
# Round-2 review (2026-08-06): the trust signal for "did the value-stripper
# actually run" must not be the perl exit code alone -- a broken/replaced
# "perl" that merely exits 0 or 1 (the same two codes a clean run uses)
# would be indistinguishable from a genuine decision and silently let a real
# --no-verify through. Verified here by shadowing "perl" on PATH with a
# minimal broken stand-in for the duration of a single invocation only (no
# system perl is touched or modified).
I1_FAKEBIN="$(tg_make_tmpdir pubguard-i1fakebin)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
printf '#!/bin/sh\nexit 1\n' > "$I1_FAKEBIN/perl"
chmod +x "$I1_FAKEBIN/perl"
I1_JSON="$(jq -nc --arg c "git commit -m x ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
printf '%s' "$I1_JSON" | PATH="$I1_FAKEBIN:$PATH" bash "$GUARD" >/dev/null 2>&1
rc=$?
if [ "$rc" -eq 2 ]; then printf 'PASS  %-62s (rc=%d)\n' "I1: real --no-verify blocked even with broken perl on PATH" "$rc"; PASS=$((PASS+1))
else printf 'FAIL  %-62s (rc=%d, want 2)\n' "I1: real --no-verify blocked even with broken perl on PATH" "$rc" >&2; FAIL=$((FAIL+1)); fi
tg_remove_tmpdir "$I1_FAKEBIN"

echo "== Bash hook-bypass R4-A: bundled short-option clusters containing n -> block =="
# Round-4 (2026-08-06): -n bundled with other boolean short options is a REAL,
# executable git invocation (verified in a throwaway repo with a genuine
# pre-commit hook: the hook was SKIPPED and the commit landed for every form
# below). The pre-round-4 check only recognised a BARE -n token, so all of
# these silently passed.
run_json "R4-A1 -nm with a message value -> block"   2 "$(jq -nc --arg c "git commit -nm msg" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-A2 -an (= -a -n) -> block"              2 "$(jq -nc --arg c "git commit -an -m msg" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-A3 -nam with a message value -> block"  2 "$(jq -nc --arg c "git commit -nam msg" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-A4 -nm\"attached quoted value\" -> block" 2 "$(jq -nc --arg c 'git commit -nm"msg"' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-A5 -nmmsg (attached bare value) -> block" 2 "$(jq -nc --arg c "git commit -nmmsg" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass R4-B: split-quote concatenation -> block (tokenizer path) =="
# The shell concatenates adjacent quoted/unquoted fragments into ONE word, so
# these all execute as the real flag. A raw substring scan cannot see them
# (the literal characters are interrupted); only exact-token matching over a
# tokenizer resolves them. This is why round 4 ORs a tokenizer check IN rather
# than (as round 1 did) replacing the substring scan with one.
NV_A="$(printf -- '--no-ver""%s' 'ify')"
NV_B="$(printf -- '--no-ver"%s"' 'ify')"
NV_C="$(printf -- '--"no-ver%s"' 'ify')"
NV_D="$(printf -- '--no-ve%srify' "''")"
NV_E="$(printf -- '--no-ver\\%s' 'ify')"
run_json "R4-B1 --no-ver\"\"ify -> block"  2 "$(jq -nc --arg c "git commit -m x $NV_A" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B2 --no-ver\"ify\" -> block"  2 "$(jq -nc --arg c "git commit -m x $NV_B" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B3 --\"no-verify\" -> block"  2 "$(jq -nc --arg c "git commit -m x $NV_C" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B4 --no-ve''rify -> block"    2 "$(jq -nc --arg c "git commit -m x $NV_D" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B5 --no-ver\\ify (backslash inside the word) -> block" 2 "$(jq -nc --arg c "git commit -m x $NV_E" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B6 -'n' -> block"             2 "$(jq -nc --arg c "git commit -m x -'n'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B7 '-'n -> block"             2 "$(jq -nc --arg c "git commit -m x '-'n" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-B8 \"-\"n -> block"           2 "$(jq -nc --arg c 'git commit -m x "-"n' '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass R4-C: the git-subcommand test must read the RAW text =="
# The quote-masking that fixes the "bash -n in a message" false positive must
# NEVER be applied to the `git commit|push` detection itself: masking the
# contents of quotes would let a quoted command hide the subcommand entirely.
# Round 4 briefly added a left word-boundary to that test and this exact case
# caught it before it shipped.
run_json "R4-C1 eval \"git commit FLAG\" (quoted command) -> block" 2 \
	"$(jq -nc --arg c "eval \"git commit ${NOVERIFY_FLAG}\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-C2 \$(git commit FLAG) subshell -> block" 2 \
	"$(jq -nc --arg c "\$(git commit -m x ${NOVERIFY_FLAG})" '{tool_name:"Bash",tool_input:{command:$c}}')"
# Global options may sit between `git` and the subcommand. `git -C <dir>` is a
# routine form in this project (the Bash tool discourages `cd`), and it was
# never even examined by the pre-round-4 `git\s+(commit|push)` test.
run_json "R4-C3 git -C <dir> commit FLAG -> block" 2 \
	"$(jq -nc --arg c "git -C /tmp/repo commit -m x ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-C4 git -C <dir> commit -n -> block" 2 \
	"$(jq -nc --arg c "git -C /tmp/repo commit -m x ${DASH_N}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-C5 git -c k=v commit FLAG -> block" 2 \
	"$(jq -nc --arg c "git -c user.name=x commit -m y ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-C6 git --no-pager commit FLAG -> block" 2 \
	"$(jq -nc --arg c "git --no-pager commit -m x ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass R4-D: the two bypasses round 3 opened -> block =="
# Both verified as TRUE bypasses by real execution (hook SKIPPED, commit
# landed) before the round-4 rewrite.
run_json "R4-D1 quoted '-sm' x FLAG 'y' -> block" 2 \
	"$(jq -nc --arg c "git commit '-sm' x ${NOVERIFY_FLAG} 'y'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-D2 -nm FLAG -> block" 2 \
	"$(jq -nc --arg c "git commit -nm ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-D3 quoted '-sm' x -n 'y' -> block" 2 \
	"$(jq -nc --arg c "git commit '-sm' x ${DASH_N} 'y'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-D4 -nm -n -> block" 2 \
	"$(jq -nc --arg c "git commit -nm ${DASH_N}" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-D5 ANSI-C quoted \$'-n' -> block" 2 \
	"$(jq -nc --arg c "git commit -m x \$'${DASH_N}'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-D6 escaped dash \\-n -> block" 2 \
	"$(jq -nc --arg c "git commit -m x \\${DASH_N}" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass R4-E: additional real-world commands that must stay allowed =="
run_json "R4-E1 commit --dry-run -> allow"   0 "$(jq -nc --arg c 'git commit -m "fix" --dry-run' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E2 multibyte message mentioning bash -n -> allow" 0 \
	"$(jq -nc --arg c "git commit -m \"日本語メッセージ bash ${DASH_N} を含む\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
# Assigned first, not inlined: an apostrophe inside an inline command
# substitution trips the macOS /bin/bash 3.2 quirk documented above, jq then
# fails, and the empty payload would have PASSED vacuously for these two
# expected-allow cases (caught by the empty-payload check in run_json).
E3_CMD="$(printf 'git commit -m "msg with %snested%s quotes and bash %s"' "'" "'" "$DASH_N")"
E3_JSON="$(jq -nc --arg c "$E3_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E3 nested single quotes inside a double-quoted message -> allow" 0 "$E3_JSON"
E4_CMD="$(printf 'git commit -m "don%st break this"' "'")"
E4_JSON="$(jq -nc --arg c "$E4_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E4 apostrophe inside a double-quoted message -> allow" 0 "$E4_JSON"
run_json "R4-E5 message says 'no-verify' without the leading dashes -> allow" 0 \
	"$(jq -nc --arg c 'git commit -m "wrap-up: no-verify policy notes"' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E6 amend --no-edit -> allow"    0 "$(jq -nc --arg c 'git commit --amend --no-edit' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E7 push --set-upstream to a branch containing -n -> allow" 0 \
	"$(jq -nc --arg c 'git push --set-upstream origin feature/add-notify-nag' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E8 tail -n20 (no git subcommand) -> allow" 0 "$(jq -nc --arg c 'tail -n20 log.txt' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E9 plain push -> allow"         0 "$(jq -nc --arg c 'git push origin main' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E10 -F message file -> allow"   0 "$(jq -nc --arg c 'git commit -F /tmp/msg.txt' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-E11 message mentioning a path with -n in it -> allow" 0 \
	"$(jq -nc --arg c 'git commit -m "see docs/run-nightly.md"' '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass R4-F: broken perl matrix -> always fail closed =="
# I1 above covers "exit 1, no output". The trust signal is the EXACT stdout
# marker, so every other way perl can malfunction must also fall through to the
# raw substring scan rather than being read as a decision.
R4F_JSON="$(jq -nc --arg c "git commit -m x ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
r4f_check() {
	local name="$1" body="$2" mode="${3:-755}" dir rc
	dir="$(tg_make_tmpdir pubguard-r4f)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	printf '%s' "$body" > "$dir/perl"
	chmod "$mode" "$dir/perl"
	printf '%s' "$R4F_JSON" | PATH="$dir:$PATH" bash "$GUARD" >/dev/null 2>&1
	rc=$?
	tg_remove_tmpdir "$dir"
	if [ "$rc" -eq 2 ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want 2)\n' "$name" "$rc" >&2; FAIL=$((FAIL+1)); fi
}
r4f_check "R4-F1 perl exits 0 silently -> fail closed"        '#!/bin/sh
exit 0
'
r4f_check "R4-F2 perl pollutes stdout before ALLOW -> fail closed" '#!/bin/sh
printf "warning: x\nALLOW"
exit 0
'
r4f_check "R4-F3 perl prints garbage -> fail closed"          '#!/bin/sh
printf xyzzy
'
r4f_check "R4-F4 perl prints truncated marker -> fail closed" '#!/bin/sh
printf ALLO
'
r4f_check "R4-F5 perl interpreter missing -> fail closed"     '#!/bin/sh
exec /nonexistent/perl "$@"
'
r4f_check "R4-F6 perl killed by a signal -> fail closed"      '#!/bin/sh
kill -9 $$
'
r4f_check "R4-F7 perl not executable -> fail closed"          '#!/bin/sh
printf ALLOW
' 644

echo "== Bash hook-bypass R4-G: no catastrophic backtracking on pathological input =="
# The masker is a \G-anchored scan with mutually exclusive branches and the
# scans are linear, but a regression here would hang the PreToolUse hook (and
# therefore the whole session), so it is asserted rather than assumed.
r4g_check() {
	local name="$1" cmd="$2" json t0 t1 el
	json="$(jq -nc --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}')"
	t0="$(date +%s)"
	printf '%s' "$json" | bash "$GUARD" >/dev/null 2>&1
	t1="$(date +%s)"
	el=$((t1 - t0))
	if [ "$el" -lt 10 ]; then printf 'PASS  %-62s (%ds)\n' "$name" "$el"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (%ds, want <10)\n' "$name" "$el" >&2; FAIL=$((FAIL+1)); fi
}
BIG_A="$(perl -e 'print "a" x 300000')"
BIG_Q="$(perl -e 'print q{"ab"} x 4000')"
BIG_U="$(perl -e 'print q{"} x 4001')"
BIG_B="$(perl -e 'print qq{\\\\} x 100000')"
BIG_E="$(perl -e 'print q{\"} x 30000')"
r4g_check "R4-G1 300k plain characters"        "git commit -m $BIG_A"
r4g_check "R4-G2 4000 balanced quote pairs"    "git commit -m $BIG_Q"
r4g_check "R4-G3 4001 unbalanced quotes"       "git commit -m $BIG_U"
r4g_check "R4-G4 100k backslashes"             "git commit -m $BIG_B"
r4g_check "R4-G5 30k escaped quotes in one string" "git commit -m \"$BIG_E\""

echo "== Bash hook-bypass R4-I: a quoted region that is ITSELF a git command -> block =="
# Review finding F1 (2026-08-06), each verified as a real bypass with actual
# commits: round 4's own quote-masking collapsed `eval "git commit -m x -n"` to
# a placeholder, so P2 lost the payload and the tokenizer saw one opaque token.
# r2 blocked these; r3 and r4 did not. `bash -c 'cd x && git commit -nm y'` is
# an ordinary agent invocation, not an adversarial one. The masker now recurses
# into a quoted region whose contents are themselves a git commit|push.
# NOTE these use the SHORT flag: R4-C1 only exercised the long one, which is
# exactly why the gap survived round 4's own battery.
run_json "R4-I1 eval \"git commit ... -n\" -> block" 2 \
	"$(jq -nc --arg c "eval \"git commit -m x ${DASH_N}\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I2 eval 'git commit ... -n' -> block" 2 \
	"$(jq -nc --arg c "eval 'git commit -m x ${DASH_N}'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I3 bash -c \"git commit ... -n\" -> block" 2 \
	"$(jq -nc --arg c "bash -c \"git commit -m x ${DASH_N}\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I4 bash -c 'git commit ... -n' -> block" 2 \
	"$(jq -nc --arg c "bash -c 'git commit -m x ${DASH_N}'" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I5 sh -c \"git commit -n -m x\" -> block" 2 \
	"$(jq -nc --arg c "sh -c \"git commit ${DASH_N} -m x\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I6 eval \"git commit -an -m x\" (bundled) -> block" 2 \
	"$(jq -nc --arg c 'eval "git commit -an -m x"' '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I7 bash -c 'cd x && git commit -nm y' -> block" 2 \
	"$(jq -nc --arg c "bash -c 'cd x && git commit -nm y'" '{tool_name:"Bash",tool_input:{command:$c}}')"
# The recursion must not swallow the false-positive fix: a MESSAGE that merely
# mentions a syntax-check flag contains no `git commit`, so it is still masked.
I8_CMD="$(printf 'bash -c %sgit commit -m "note bash %s here"%s' "'" "$DASH_N" "'")"
I8_JSON="$(jq -nc --arg c "$I8_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I8 wrapper whose message merely mentions bash -n -> allow" 0 "$I8_JSON"
I9_CMD="$(printf 'bash -c "git commit -m %sdocs mention bash %s%s"' "'" "$DASH_N" "'")"
I9_JSON="$(jq -nc --arg c "$I9_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"
run_json "R4-I9 nested quoting, message only -> allow" 0 "$I9_JSON"

echo "== Bash hook-bypass R4-N: line continuation between git and the subcommand -> block =="
# Review finding F6: `git \<newline> commit ...` was never recognised as a git
# invocation at all, in every round including r0. One-character fix: the
# separators now accept a backslash.
N1_CMD="$(printf 'git \\\ncommit -m x %s' "$NOVERIFY_FLAG")"
run_json "R4-N1 line continuation before the subcommand -> block" 2 \
	"$(jq -nc --arg c "$N1_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"
N2_CMD="$(printf 'git \\\ncommit -m x %s' "$DASH_N")"
run_json "R4-N2 same, short flag -> block" 2 \
	"$(jq -nc --arg c "$N2_CMD" '{tool_name:"Bash",tool_input:{command:$c}}')"

echo "== Bash hook-bypass R4-M: the raw long-flag scan runs even when perl says ALLOW =="
# Review finding F7: the exact-marker contract cannot tell a working perl from
# a stand-in that prints ALLOW, and the realistic cause is an accident (a
# broken PATH), not an attacker. The raw grep for the long flag is now
# unconditional -- one grep, and perl no longer has to be trusted for it.
M_DIR="$(tg_make_tmpdir pubguard-r4m)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
printf '#!/bin/sh\nprintf ALLOW\n' > "$M_DIR/perl"
chmod 755 "$M_DIR/perl"
M1_JSON="$(jq -nc --arg c "git commit -m x ${NOVERIFY_FLAG}" '{tool_name:"Bash",tool_input:{command:$c}}')"
printf '%s' "$M1_JSON" | PATH="$M_DIR:$PATH" bash "$GUARD" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && { printf 'PASS  %-62s (rc=%d)\n' "R4-M1 perl says ALLOW but the long flag is real -> block" "$rc"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (rc=%d, want 2)\n' "R4-M1 perl says ALLOW but the long flag is real -> block" "$rc" >&2; FAIL=$((FAIL+1)); }
# ...and it must NOT be extended to -n, which would resurrect the reported FP.
M2_JSON="$(jq -nc --arg c "git commit -m \"docs: mention bash ${DASH_N} check\"" '{tool_name:"Bash",tool_input:{command:$c}}')"
printf '%s' "$M2_JSON" | PATH="$M_DIR:$PATH" bash "$GUARD" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 0 ] && { printf 'PASS  %-62s (rc=%d)\n' "R4-M2 same stand-in perl, FP message -> still allow" "$rc"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (rc=%d, want 0)\n' "R4-M2 same stand-in perl, FP message -> still allow" "$rc" >&2; FAIL=$((FAIL+1)); }
tg_remove_tmpdir "$M_DIR"

echo "== R4-L: the CONTENT scanner must fail closed, in every mode =="
# Review finding F3: round 4's "8 modes fail closed" covered only the Bash
# branch. With perl broken, a Write carrying a real public IP returned 0 --
# and so did --diff, which is the layer-2 pre-commit backstop that makes
# "nothing reaches history" true. Completion is now proved by a trailing
# marker, the same positive-marker contract the Bash branch already used.
r4l_check() {
	local name="$1" exp="$2" body="$3" mode="$4" bin="$5" dir rc
	dir="$(tg_make_tmpdir pubguard-r4l)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	printf '%s' "$body" > "$dir/$bin"
	chmod 755 "$dir/$bin"
	if [ "$mode" = "write" ]; then
		jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}' \
			| PATH="$dir:$PATH" bash "$GUARD" >/dev/null 2>&1
	elif [ "$mode" = "diff" ]; then
		printf -- '+++ b/x.md\n+host %s\n ctx' "$PUB_IP" \
			| PATH="$dir:$PATH" bash "$GUARD" --diff >/dev/null 2>&1
	else
		printf 'host %s:9651' "$PUB_IP" | PATH="$dir:$PATH" bash "$GUARD" --text >/dev/null 2>&1
	fi
	rc=$?
	tg_remove_tmpdir "$dir"
	if [ "$rc" -eq "$exp" ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$name" "$rc" "$exp" >&2; FAIL=$((FAIL+1)); fi
}
PERL_DEAD='#!/bin/sh
exit 1
'
PERL_MUTE='#!/bin/sh
exit 0
'
PERL_JUNK='#!/bin/sh
printf zzz
'
r4l_check "R4-L1 --text, perl crashes -> block"           1 "$PERL_DEAD" text  perl
r4l_check "R4-L2 --text, perl silent -> block"            1 "$PERL_MUTE" text  perl
r4l_check "R4-L3 --text, perl garbage -> block"           1 "$PERL_JUNK" text  perl
r4l_check "R4-L4 --diff (layer 2), perl crashes -> block" 1 "$PERL_DEAD" diff  perl
r4l_check "R4-L5 --diff (layer 2), perl silent -> block"  1 "$PERL_MUTE" diff  perl
r4l_check "R4-L6 Write, perl crashes -> block"            2 "$PERL_DEAD" write perl
r4l_check "R4-L7 Write, perl silent -> block"             2 "$PERL_MUTE" write perl
# A jq that exists but does not parse used to yield a garbage tool name, which
# fell through "other tools -> allow" and let every call past unexamined.
r4l_check "R4-L8 Write, jq silent -> block"               2 "$PERL_MUTE" write jq
r4l_check "R4-L9 Write, jq garbage -> block"              2 "$PERL_JUNK" write jq
# A WORKING scanner must still allow clean content (no blanket over-block).
run_text "R4-L10 working scanner, clean text -> allow"    0 --text "the validator is healthy"
run_text "R4-L11 working scanner, clean diff -> allow"    0 --diff "$(printf '+++ b/x.md\n+all good\n ctx')"

echo "== Write/Edit =="
run_json "write public IP -> tracked README block" 2 "$(jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
run_json "write phone -> tracked README block"     2 "$(jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "tel $FAKE_PHONE" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
run_json "write clean -> tracked allow"            0 "$(jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "all good" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
run_json "write IP -> path OUTSIDE repo allow"     0 "$(jq -nc --arg fp "/tmp/x.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
run_json "edit forbidden word -> tracked block"    2 "$(jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "$TEST_WORD" '{tool_name:"Edit",tool_input:{file_path:$fp,new_string:$c}}')"
run_json "multiedit public IP -> block"            2 "$(jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "host $PUB_IP" '{tool_name:"MultiEdit",tool_input:{file_path:$fp,edits:[{old_string:"a",new_string:"b"},{old_string:"c",new_string:$c}]}}')"
run_json "read tool -> allow"                      0 "$(jq -nc '{tool_name:"Read",tool_input:{file_path:"/x"}}')"

echo "== gitignore-skip =="
# This section USED TO manufacture an ignored path by appending a line to the
# repository's info/exclude. That file lives in the COMMON git dir shared by
# every worktree of the repository, so the mutation was visible to — and
# stompable by — every other checkout. Measured 2026-08-14 with two concurrent
# runs: each run's xg_selfheal stripped the OTHER run's marker line before that
# run's assertion could read it, and either run's xg_restore could overwrite
# the other's line, so "is this path ignored?" was being answered by a race.
#
# It no longer manufactures anything. `*.log` is in the repository's TRACKED
# .gitignore, so an ignored path inside the real repo is available without
# writing to any shared state at all. G-0 below refuses to let the "allow" be
# read as a pass unless git really does ignore that path, and G-2 pins the
# allow to the ignore rule specifically.
#
# exclude-hygiene.sh is still sourced: pg_cleanup needs xg_install_traps (the
# handler idiom that TERMINATES), and F2 further down still exercises the whole
# snapshot / restore / self-heal machinery against a throwaway repository.
. "${REPO_ROOT}/tests/publish-guard/exclude-hygiene.sh"
H_ROOT=""
DENY_TMP=""
pg_cleanup() {
	xg_restore
	# Scratch fixtures created later in the suite. Removing them here as well
	# means an interrupt anywhere after this point does not strand a temp dir
	# containing a registered git worktree.
	if [ -n "$H_ROOT" ] && [ -d "$H_ROOT" ]; then
		(cd "$H_ROOT/main-checkout" 2>/dev/null && git worktree remove --force ../linked-wt) >/dev/null 2>&1
		tg_remove_tmpdir "$H_ROOT"
	fi
	H_ROOT=""
	if [ -n "$DENY_TMP" ]; then rm -f "$DENY_TMP"; fi
	DENY_TMP=""
	return 0
}
xg_install_traps pg_cleanup

# Resolve the shared info/exclude with the SHIPPED resolver (a linked worktree
# spells it differently from a main checkout, which is the whole reason that
# function exists), record its state, then blank XG_EXCL immediately. Nothing
# from here on may write to it, and blanking it means xg_restore — which
# removes the file outright when XG_EXISTED is 0 — can never reach it either.
xg_resolve "$REPO_ROOT"
SHARED_EXCL="$XG_EXCL"
XG_EXCL=""
if [ -f "$SHARED_EXCL" ]; then SHARED_EXCL_SHA0="$(shasum < "$SHARED_EXCL")"; else SHARED_EXCL_SHA0="ABSENT"; fi

IGN_NAME="guardtest-ignored-$$.log"
# G-0 is a precondition, not a behaviour: without it a green "allow" below
# could equally mean the .gitignore rule this fixture relies on was removed and
# the guard allowed the write for some entirely different reason.
if git -C "$REPO_ROOT" check-ignore -q "$REPO_ROOT/$IGN_NAME" 2>/dev/null; then
	printf 'PASS  %-62s\n' "G-0 fixture precondition: git really ignores the fixture path"; PASS=$((PASS+1))
else
	printf 'FAIL  %-62s (%s)\n' "G-0 fixture precondition: git really ignores the fixture path" "check-ignore says NOT ignored — has *.log left .gitignore?" >&2; FAIL=$((FAIL+1))
fi
run_json "G-1 write IP into gitignored file -> allow"  0 "$(jq -nc --arg fp "$REPO_ROOT/$IGN_NAME" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
# G-2 control: same payload, same repo, a path git does NOT ignore. Pins the
# allow above to the ignore rule rather than to anything else about the path.
run_json "G-2 control: same IP at a non-ignored path -> block" 2 "$(jq -nc --arg fp "$REPO_ROOT/guardtest-ignored-$$.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
pg_cleanup

echo "== F2: the suite's own info/exclude hygiene (hermetic: throwaway repo) =="
# Everything above ran against the REAL shared info/exclude. These assertions
# run the same functions against a repository created for the purpose, so they
# can kill a process mid-mutation without ever risking the real one.
XG_T="$(tg_make_tmpdir pubguard-xg)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
(cd "$XG_T" && git init -q repo) >/dev/null 2>&1
XG_REPO="$XG_T/repo"
XG_TARGET="$XG_REPO/.git/info/exclude"
mkdir -p "$(dirname "$XG_TARGET")"
printf '%s\n' "# operator's own rules" "scratch-notes.md" > "$XG_TARGET"
XG_SHA="$(shasum < "$XG_TARGET")"

# A harness that uses the SHIPPED helper exactly as the section above does,
# then holds the mutation in place long enough to be signalled deterministically.
# $1 = "trap" or "notrap" — the notrap variant is the built-in mutation control:
# if the file came back byte-identical without the trap, the trap would be
# pinning nothing.
cat > "$XG_T/harness.sh" <<HEOF
set -u
. "${REPO_ROOT}/tests/publish-guard/exclude-hygiene.sh"
xg_resolve "$XG_REPO"
xg_selfheal
xg_snapshot
[ "\$1" = "trap" ] && xg_install_traps xg_restore
printf '%s\n' "guardtest-ignored-harness.md" >> "\$XG_EXCL"
sleep 20
xg_restore
HEOF

xg_kill_harness() {   # $1 = trap|notrap  $2 = signal -> echoes "<rc> <verdict>"
	local mode="$1" sig="$2" pid n=0 rc=0
	bash "$XG_T/harness.sh" "$mode" >/dev/null 2>&1 &
	pid=$!
	while [ "$n" -lt 400 ]; do
		grep -q '^guardtest-ignored-harness' "$XG_TARGET" 2>/dev/null && break
		kill -0 "$pid" 2>/dev/null || break
		n=$((n + 1))
		perl -e 'select undef,undef,undef,0.02'
	done
	kill -"$sig" "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null || rc=$?
	if [ "$(shasum < "$XG_TARGET")" = "$XG_SHA" ]; then printf '%s restored' "$rc"; else printf '%s LEAKED' "$rc"; fi
}

# The backups are made under $XG_TMPD (exclude-hygiene.sh; $TMPDIR, which on macOS is NOT /tmp,
# and no `mktemp -t`, which ignores $TMPDIR there) — globbing /tmp here would
# make the "no stranded backup" assertion vacuous. Count in that location,
# and count rather than test existence so an unrelated leftover cannot mask a
# new one.
#
# Scoped to $XG_BACKUP_PREFIX — this run's XG_RUN_ID, set in exclude-hygiene.sh
# — instead of to every pubguard backup on the machine. A machine-wide glob
# made all three of these assertions read, and the `rm -f` below DELETE, files
# belonging to other concurrent runs of this suite. Measured 2026-08-14: two
# parallel runs both failed F2-4, because the other run's backup was already
# sitting there before the control had run; and a run whose backup is deleted
# while its harness is still sleeping reports F2-1 as LEAKED, since xg_restore
# then has nothing to copy back. The F2 harness inherits XG_RUN_ID, so the
# backup the control must observe is still in scope here.
# XG_TMPD (where exclude-hygiene.sh's mktemp makes the backups) is defined there, once.
xg_backups() { ls "$XG_TMPD"/"$XG_BACKUP_PREFIX".* 2>/dev/null | wc -l | tr -d ' '; }
XG_BK0="$(xg_backups)"

XG_R="$(xg_kill_harness trap TERM)"
case "$XG_R" in
	"143 restored")
		printf 'PASS  %-62s (%s)\n' "F2-1 SIGTERM mid-mutation: restored byte-identical" "$XG_R"; PASS=$((PASS+1)) ;;
	*)
		printf 'FAIL  %-62s (got: %s, want "143 restored")\n' "F2-1 SIGTERM mid-mutation restores byte-identical" "$XG_R" >&2; FAIL=$((FAIL+1)) ;;
esac
[ "$(xg_backups)" -eq "$XG_BK0" ] \
	&& { printf 'PASS  %-62s\n' "F2-2 SIGTERM strands no mktemp backup"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (%s -> %s)\n' "F2-2 SIGTERM strands no mktemp backup" "$XG_BK0" "$(xg_backups)" >&2; FAIL=$((FAIL+1)); }

# Control: WITHOUT the trap the very same kill must leave both the line and the
# backup behind. Without this, F2-1/F2-2 would also "pass" if the mutation
# never landed at all, i.e. they would pin nothing.
XG_R="$(xg_kill_harness notrap TERM)"
case "$XG_R" in
	*LEAKED)
		printf 'PASS  %-62s (%s)\n' "F2-3 control: no trap -> the same kill LEAKS the line" "$XG_R"; PASS=$((PASS+1)) ;;
	*)
		printf 'FAIL  %-62s (got: %s, want LEAKED)\n' "F2-3 control: no trap must leak (else F2-1 pins nothing)" "$XG_R" >&2; FAIL=$((FAIL+1)) ;;
esac
[ "$(xg_backups)" -gt "$XG_BK0" ] \
	&& { printf 'PASS  %-62s\n' "F2-4 control: no trap -> the mktemp backup is stranded"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (still %s)\n' "F2-4 control: no trap must strand a backup (else F2-2 pins nothing)" "$(xg_backups)" >&2; FAIL=$((FAIL+1)); }
rm -f "$XG_TMPD"/"$XG_BACKUP_PREFIX".*

# Self-heal: what F2-3 just produced is exactly what a SIGKILL leaves behind,
# and no trap can cover that. Strand two more lines around it, then prove one
# pass removes all three while leaving every other line byte-identical.
{ printf '%s\n' "guardtest-ignored-1111.md"; cat "$XG_TARGET"; printf '%s\n' "guardtest-ignored-2222.md"; } > "$XG_T/staged"
cat "$XG_T/staged" > "$XG_TARGET"
XG_STRANDED="$(grep -c '^guardtest-ignored-' "$XG_TARGET")"
[ "$XG_STRANDED" -eq 3 ] \
	&& { printf 'PASS  %-62s (%d lines)\n' "F2-5 self-heal fixture: stranded lines are present first" "$XG_STRANDED"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (%d lines, want 3)\n' "F2-5 self-heal fixture: stranded lines are present first" "$XG_STRANDED" >&2; FAIL=$((FAIL+1)); }
XG_EXCL="$XG_TARGET"
xg_selfheal
[ "$(grep -c '^guardtest-ignored-' "$XG_TARGET" || true)" -eq 0 ] \
	&& { printf 'PASS  %-62s\n' "F2-6 self-heal removes every stranded line"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s\n' "F2-6 self-heal removes every stranded line" >&2; FAIL=$((FAIL+1)); }
[ "$(shasum < "$XG_TARGET")" = "$XG_SHA" ] \
	&& { printf 'PASS  %-62s\n' "F2-7 self-heal leaves the operator's own rules byte-identical"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s\n' "F2-7 self-heal leaves the operator's own rules byte-identical" >&2; FAIL=$((FAIL+1)); }
XG_EXCL=""
tg_remove_tmpdir "$XG_T"

echo "== R4-H: repo membership must survive path aliasing (else the write is never scanned) =="
# Round-4 triage (2026-08-06). Membership used to be a raw string prefix
# compare of tool_input.file_path against `git rev-parse --show-toplevel`,
# which is derived from the CWD. Any aliasing between the two spellings made
# the guard skip the file entirely -- silently, with rc=0. All four cases below
# were reproduced with a real public IPv4 payload that then went unscanned.
run_json_cwd() {
	local name="$1" exp="$2" cwd="$3" json="$4" rc
	if [ -z "$json" ]; then
		printf 'FAIL  %-62s (empty JSON payload: the case never ran)\n' "$name" >&2
		FAIL=$((FAIL+1)); return
	fi
	rc=0
	printf '%s' "$json" | ( cd "$cwd" 2>/dev/null && bash "$GUARD" ) >/dev/null 2>&1 || rc=$?
	if [ "$rc" -eq "$exp" ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$name" "$rc" "$exp" >&2; FAIL=$((FAIL+1)); fi
}
H_ROOT="$(tg_make_tmpdir pubguard-h)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
# mktemp on macOS hands back a path under /var, itself a symlink to /private/var,
# so this exercises the logical-vs-physical mismatch with no special setup.
H_PHYS="$( cd "$H_ROOT" && pwd -P )"
(
	cd "$H_ROOT" || exit 0
	git init -q main-checkout 2>/dev/null
	cd main-checkout || exit 0
	git -c user.email=t@example.com -c user.name=T commit -q --allow-empty -m seed 2>/dev/null
	git worktree add -q ../linked-wt -b guardtest-h 2>/dev/null
) >/dev/null 2>&1
H_MAIN="$H_ROOT/main-checkout"
H_WT="$H_ROOT/linked-wt"
H_OTHER="$H_ROOT/unrelated-repo"
mkdir -p "$H_OTHER" && (cd "$H_OTHER" && git init -q .) >/dev/null 2>&1
if [ -d "$H_WT" ] && [ -d "$H_OTHER/.git" ]; then
	# 1. logical vs physical spelling of the very same file
	run_json_cwd "R4-H1 logical path (via symlinked ancestor) -> block" 2 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_MAIN/leak.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H2 physical path of the same file -> block" 2 "$H_PHYS/main-checkout" \
		"$(jq -nc --arg fp "$H_PHYS/main-checkout/leak.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	# 2. a LINKED WORKTREE of the same repository, hook running from the main
	#    checkout -- this project's standard subagent workflow, and the case
	#    where every agent write was previously skipped
	run_json_cwd "R4-H3 write into a linked worktree, cwd = main checkout -> block" 2 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_WT/leak.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H4 edit into a linked worktree, cwd = main checkout -> block" 2 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_WT/leak.md" --arg c "host $PUB_IP" '{tool_name:"Edit",tool_input:{file_path:$fp,new_string:$c}}')"
	run_json_cwd "R4-H5 worktree subdir that does not exist yet -> block" 2 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_WT/no/such/dir/leak.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	# 3. the fix must NOT over-reach: a genuinely unrelated repository and
	#    ordinary out-of-repo scratch paths stay skipped
	run_json_cwd "R4-H6 unrelated repository -> allow" 0 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_OTHER/notes.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H7 out-of-repo scratch path -> allow" 0 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_ROOT/scratch.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	# 4. this repository's own tracked file must be scanned when the hook runs
	#    from the MAIN checkout of the same repository -- the real deployment
	#    (CLAUDE_PROJECT_DIR) whenever the suite or an agent works in a
	#    worktree. Four Write/Edit assertions above silently flipped to PASS
	#    with rc=0 depending on the caller's directory before this was fixed.
	SELF_COMMON="$(git -C "$REPO_ROOT" rev-parse --git-common-dir 2>/dev/null)"
	case "$SELF_COMMON" in
		/*) : ;;
		*)  SELF_COMMON="$REPO_ROOT/${SELF_COMMON:-.git}" ;;
	esac
	SELF_MAIN="$(dirname "$SELF_COMMON")"
	run_json_cwd "R4-H8 tracked README block holds with cwd = the main checkout" 2 "$SELF_MAIN" \
		"$(jq -nc --arg fp "$REPO_ROOT/README.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"

	# 5. a gitignored file INSIDE a linked worktree must stay skipped. This
	#    pins the worktree-local check-ignore attempt: without it the file is
	#    unresolvable from the main checkout and would newly be scanned
	#    (measured: rc=0 -> rc=2). Nothing else in the suite covers it.
	printf '%s\n' "guardtest-ignored-wt.md" > "$H_WT/.gitignore"
	run_json_cwd "R4-H9 gitignored file inside a linked worktree -> allow" 0 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_WT/guardtest-ignored-wt.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	# ...while a NON-ignored sibling in the same worktree is still scanned, so
	#    the assertion above cannot pass by skipping the whole worktree.
	run_json_cwd "R4-H10 non-ignored sibling in that worktree -> block" 2 "$H_MAIN" \
		"$(jq -nc --arg fp "$H_WT/not-ignored.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"

	# 6. case aliasing. Inside the guard `pwd -P` resolves symlinks but leaves
	#    the CASE exactly as typed (measured with `bash -x`), so on a
	#    case-insensitive volume two spellings of one directory canonicalise to
	#    two different strings and the guard reported "outside": rc=0,
	#    unscanned, in r3 and in round 4 as first shipped. Membership is now
	#    decided by inode identity instead.
	#
	#    The SHAPE matters. `git rev-parse --git-common-dir` answers with an
	#    absolute path from a linked WORKTREE -- which re-normalises the case by
	#    accident -- but with a bare `.git` from a MAIN checkout, where it is
	#    resolved relative to the already-aliased directory and the alias
	#    survives. Only the main-checkout shape escapes, so that is the shape
	#    asserted here: an assertion built on the worktree passes even with the
	#    fix reverted, i.e. pins nothing. Skipped (never silently passed) where
	#    the filesystem is case-sensitive and the premise does not hold.
	pg_case_alias() {
		local base="$1" cand
		for cand in "$(printf '%s' "$base" | tr 'A-Z' 'a-z')" \
		            "$(printf '%s' "$base" | tr 'a-z' 'A-Z')"; do
			if [ "$cand" != "$base" ] && [ -d "$cand" ] && [ "$cand" -ef "$base" ]; then
				printf '%s' "$cand"; return 0
			fi
		done
		return 1
	}
	H_ALIAS="$(pg_case_alias "$H_MAIN" || true)"
	S_ALIAS="$(pg_case_alias "$SELF_MAIN" || true)"
	if [ -n "$H_ALIAS" ]; then
		run_json_cwd "R4-H11 case-aliased path in a plain checkout -> block" 2 "$H_MAIN" \
			"$(jq -nc --arg fp "$H_ALIAS/leak.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	else
		printf 'SKIP  %-62s (case-sensitive filesystem)\n' "R4-H11 case-aliased path in a plain checkout"
		SKIP=$((SKIP+1))
	fi
	if [ -n "$S_ALIAS" ]; then
		# The reviewer's exact measurement, against this repository's own main
		# checkout: rc=0 and unscanned before the fix.
		run_json_cwd "R4-H12 case-aliased path in THIS repo's main checkout -> block" 2 "$SELF_MAIN" \
			"$(jq -nc --arg fp "$S_ALIAS/README.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	else
		printf 'SKIP  %-62s (case-sensitive filesystem)\n' "R4-H12 case-aliased path in this repo's main checkout"
		SKIP=$((SKIP+1))
	fi
else
	printf 'FAIL  %-62s (fixture setup failed)\n' "R4-H fixture (worktree + unrelated repo)" >&2
	FAIL=$((FAIL+1))
fi
(cd "$H_MAIN" 2>/dev/null && git worktree remove --force ../linked-wt) >/dev/null 2>&1
tg_remove_tmpdir "$H_ROOT"

echo "== R4-H13+: SDD worktree NESTED in the main checkout (<repo>/.claude/worktrees/<name>) =="
# 2026-10-07 audits: this project's SDD worktrees live physically inside the
# main checkout, whose .gitignore has `.claude/*`. Ignore status used to be
# asked of the main checkout first, which answered "ignored" for every file
# in such a worktree -- tracked ones included -- so agent edits there were
# never scanned (R4-H8 failed whenever the suite itself ran from a worktree).
# This fixture reproduces the exact layout independently of where the suite
# runs, so the property is pinned from the main checkout too.
N_ROOT="$(tg_make_tmpdir pubguard-n)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
N_MAIN="$N_ROOT/main-checkout"
N_WT="$N_MAIN/.claude/worktrees/x"
(
	mkdir -p "$N_MAIN" && cd "$N_MAIN" || exit 0
	git init -q . 2>/dev/null
	printf '%s\n' '.claude/*' 'scratch.md' 'docs/tasks/' > .gitignore
	printf 'clean\n' > tracked.md
	mkdir -p docs/tasks && printf 'clean\n' > docs/tasks/forced.md
	git add .gitignore tracked.md && git add -f docs/tasks/forced.md
	git -c user.email=t@example.com -c user.name=T commit -q -m seed 2>/dev/null
	git worktree add -q .claude/worktrees/x -b guardtest-n 2>/dev/null
) >/dev/null 2>&1
if [ -f "$N_WT/tracked.md" ] && git -C "$N_MAIN" check-ignore -q "$N_WT/tracked.md" 2>/dev/null; then
	# The precondition above IS the bug's premise: the main checkout calls a
	# tracked worktree file ignored. Without it the cases below pin nothing.
	run_json_cwd "R4-H13 Edit of a TRACKED file in a nested worktree, cwd = main -> block" 2 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_WT/tracked.md" --arg c "host $PUB_IP" '{tool_name:"Edit",tool_input:{file_path:$fp,new_string:$c}}')"
	run_json_cwd "R4-H14 Write of a TRACKED file in a nested worktree, cwd = main -> block" 2 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_WT/tracked.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H15 same, cwd = the nested worktree itself -> block" 2 "$N_WT" \
		"$(jq -nc --arg fp "$N_WT/tracked.md" --arg c "host $PUB_IP" '{tool_name:"Edit",tool_input:{file_path:$fp,new_string:$c}}')"
	run_json_cwd "R4-H16 new non-ignored file in a nested worktree -> block" 2 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_WT/new/dir/leak.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H17 force-tracked file under an ignored dir in a nested worktree -> block" 2 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_WT/docs/tasks/forced.md" --arg c "host $PUB_IP" '{tool_name:"Edit",tool_input:{file_path:$fp,new_string:$c}}')"
	# ...and genuinely ignored files keep their previous behaviour (skipped).
	run_json_cwd "R4-H18 ignored scratch file in a nested worktree -> allow" 0 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_WT/scratch.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H19 untracked file under ignored docs/tasks/ in a nested worktree -> allow" 0 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_WT/docs/tasks/new-task.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H20 main checkout's own ignored .claude/ file (not a worktree) -> allow" 0 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_MAIN/.claude/notes.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	run_json_cwd "R4-H21 not-yet-created worktree dir under .claude/worktrees -> allow" 0 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_MAIN/.claude/worktrees/y/tracked.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
	# A nested but UNRELATED repository under the ignored .claude/ keeps the
	# old answer (ignored by the main checkout -> skipped): the fix only trusts
	# a worktree of the SAME repository.
	mkdir -p "$N_MAIN/.claude/other" && (cd "$N_MAIN/.claude/other" && git init -q .) >/dev/null 2>&1
	run_json_cwd "R4-H22 unrelated nested repo under ignored .claude/ -> allow" 0 "$N_MAIN" \
		"$(jq -nc --arg fp "$N_MAIN/.claude/other/notes.md" --arg c "host $PUB_IP" '{tool_name:"Write",tool_input:{file_path:$fp,content:$c}}')"
else
	printf 'FAIL  %-62s (fixture setup failed or premise absent)\n' "R4-H13+ nested worktree fixture" >&2
	FAIL=$((FAIL+1))
fi
(cd "$N_MAIN" 2>/dev/null && git worktree remove --force .claude/worktrees/x) >/dev/null 2>&1
tg_remove_tmpdir "$N_ROOT"

echo "== local denylist (exact substring, incl. embedded) =="
DENY_TMP="$(mktemp -t pubguard-deny.XXXXXX)"
printf '%s\n' "# c" "SecretHostAlias" > "$DENY_TMP"
FYD_PUBLISH_DENYLIST="$DENY_TMP" bash "$GUARD" --text >/dev/null 2>&1 <<<"connect SecretHostAlias xyz"; rc=$?
[ "$rc" -eq 1 ] && { printf 'PASS  %-62s (rc=%d)\n' "denylist substring embedded -> block" "$rc"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (rc=%d, want 1)\n' "denylist substring embedded -> block" "$rc" >&2; FAIL=$((FAIL+1)); }
FYD_PUBLISH_DENYLIST="$DENY_TMP" bash "$GUARD" --text >/dev/null 2>&1 <<<"nothing here"; rc=$?
[ "$rc" -eq 0 ] && { printf 'PASS  %-62s (rc=%d)\n' "denylist clean -> allow" "$rc"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (rc=%d, want 0)\n' "denylist clean -> allow" "$rc" >&2; FAIL=$((FAIL+1)); }
rm -f "$DENY_TMP"

echo "== NUL: a NUL byte is read as one space, never dropped, never a reason to skip the text =="
# Design 5.4 / 5.5: the guard decides how a NUL falls (one space: no glued words,
# no split lines, the leading + of a diff line kept). git diff of a binary file
# carries NUL bytes; grep calls such input binary and printed one line, so a
# commit holding one binary file let the text files of the same commit through.
# A Bash command with a NUL is refused (it has no legitimate use, and what the
# shell would really run is not known).
# This section sits before the SEG section on purpose: the regression net reads
# the SEG and heredoc sections by their markers and must not read this one.
run_feed() {
	local name="$1" exp="$2" feed="$3" rc
	shift 3
	"$feed" | env ${FEED_LC:+LC_ALL="$FEED_LC"} bash "$GUARD" "$@" >/dev/null 2>&1
	rc=$?
	if [ "$rc" -eq "$exp" ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$name" "$rc" "$exp" >&2; FAIL=$((FAIL+1)); fi
}
feed_diff_nul_ip()      { printf '+++ b/x.bin\n+\000\000\000\n+host %s\n' "$PUB_IP"; }
feed_diff_nul_only()    { printf '+++ b/x.bin\n+\000\000\000\n+all clear\n'; }
feed_diff_word_nul()    { printf '+++ b/x.md\n+%s\000abc\n' "$TEST_WORD"; }
# The shape of the real binary-plus-text commit: a signature file of NUL-bearing
# lines (20 of them), then a text file of the same commit.
feed_diff_binary_shape() {
	local i
	printf 'diff --git a/x.sig b/x.sig\n--- /dev/null\n+++ b/x.sig\n@@ -0,0 +1,20 @@\n'
	for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do printf '+\060\201\377\000\000\001\002\200\n'; done
	printf 'diff --git a/y.txt b/y.txt\n--- /dev/null\n+++ b/y.txt\n@@ -0,0 +1 @@\n+sig %s\n' "$1"
}
feed_binary_shape_ip()    { feed_diff_binary_shape "$PUB_IP"; }
feed_binary_shape_clean() { feed_diff_binary_shape "ok"; }
feed_text_word_nul()      { printf '%s\000abc' "$TEST_WORD"; }
feed_text_clean_nul()     { printf 'all\000clear'; }
feed_text_ip_glue_nul()   { printf 'host 999\000%s' "$PUB_IP"; }
feed_diff_bad_utf8_ip()   { printf '+++ b/x.md\n+\377\376 host %s\n' "$PUB_IP"; }
feed_diff_bad_utf8_clean() { printf '+++ b/x.md\n+\377\376 all clear\n'; }

run_feed "NUL-D1 --diff: a NUL line then a public IP line -> block"        1 feed_diff_nul_ip --diff
run_feed "NUL-D2 --diff: a NUL line, clean text -> allow"                  0 feed_diff_nul_only --diff
run_feed "NUL-D3 --diff: forbidden word, NUL, letters (glued) -> block"    1 feed_diff_word_nul --diff
run_feed "NUL-D4 --diff: binary-file shape + text file with a public IP -> block" 1 feed_binary_shape_ip --diff
run_feed "NUL-D5 --diff: binary-file shape + clean text file -> allow"     0 feed_binary_shape_clean --diff
# The real commit that showed the hole, when the history has it (a shallow clone
# does not).
if git cat-file -e 9da6573^{commit} 2>/dev/null; then
	feed_real_binary_commit()    { git show --format= -U0 -m --first-parent --root --text --no-textconv --no-ext-diff --no-color 9da6573; }
	feed_real_binary_commit_ip() { feed_real_binary_commit; printf 'diff --git a/x.md b/x.md\n--- /dev/null\n+++ b/x.md\n@@ -0,0 +1 @@\n+host %s\n' "$PUB_IP"; }
	run_feed "NUL-D6 --diff: the real binary commit + a public IP line -> block" 1 feed_real_binary_commit_ip --diff
	run_feed "NUL-D7 --diff: the real binary commit alone -> allow"            0 feed_real_binary_commit --diff
else
	printf 'SKIP  %-62s (no 9da6573 in this clone)\n' "NUL-D6/D7 the real binary commit"; SKIP=$((SKIP+1))
fi
run_feed "NUL-T1 --text: forbidden word, NUL, letters (glued) -> block"    1 feed_text_word_nul --text
run_feed "NUL-T2 --text: a NUL in clean text -> allow"                     0 feed_text_clean_nul --text
run_feed "NUL-T3 --text: digits, NUL, public IP (glued into no IP) -> block" 1 feed_text_ip_glue_nul --text

# A UTF-8 locale for the bytes that are not UTF-8. The first locale of the list
# that this machine really has (charmap UTF-8); none -> SKIP, not a silent pass.
UTF8_LOCALE=""
for pg_l in C.UTF-8 en_US.UTF-8 en_US.utf8 C.utf8; do
	if [ "$(LC_ALL="$pg_l" locale charmap 2>/dev/null)" = "UTF-8" ]; then UTF8_LOCALE="$pg_l"; break; fi
done
if [ -n "$UTF8_LOCALE" ]; then
	FEED_LC="$UTF8_LOCALE"
	run_feed "NUL-U1 --diff: bytes that are not UTF-8 + a public IP, UTF-8 locale -> block" 1 feed_diff_bad_utf8_ip --diff
	run_feed "NUL-U2 --diff: bytes that are not UTF-8, clean, UTF-8 locale -> allow"       0 feed_diff_bad_utf8_clean --diff
	FEED_LC=""
else
	printf 'SKIP  %-62s (no UTF-8 locale here)\n' "NUL-U1/U2 bytes that are not UTF-8"; SKIP=$((SKIP+1))
fi

# The Claude hook: the JSON carries the NUL as \u0000 (assembled with printf so
# the NUL never passes through a bash variable).
nul_json() { printf '{"tool_name":"%s","tool_input":%s}' "$1" "$2"; }
NUL_FP="${REPO_ROOT}/README.md"
nul_write() { nul_json Write "$(printf '{"file_path":"%s","content":"%s"}' "$NUL_FP" "$1")"; }
nul_edit()  { nul_json Edit "$(printf '{"file_path":"%s","old_string":"a","new_string":"%s"}' "$NUL_FP" "$1")"; }
nul_multi() { nul_json MultiEdit "$(printf '{"file_path":"%s","edits":[{"old_string":"a","new_string":null},{"old_string":"b","new_string":"%s"}]}' "$NUL_FP" "$1")"; }
nul_bash()  { nul_json Bash "$(printf '{"command":"%s"}' "$1")"; }
NUL_ESC='\u0000'
NUL_WORD_GLUE="${TEST_WORD}${NUL_ESC}abc"
run_json "NUL-W1 Write: \\u0000 and a public IP -> block"         2 "$(nul_write "x${NUL_ESC}host ${PUB_IP}")"
run_json "NUL-W2 Write: forbidden word, \\u0000, letters -> block" 2 "$(nul_write "$NUL_WORD_GLUE")"
run_json "NUL-W3 Write: \\u0000 in clean text -> allow"           0 "$(nul_write "all${NUL_ESC}clear")"
run_json "NUL-W4 Edit: forbidden word, \\u0000, letters -> block" 2 "$(nul_edit "$NUL_WORD_GLUE")"
run_json "NUL-W5 MultiEdit: forbidden word, \\u0000, letters (after a null edit) -> block" 2 "$(nul_multi "$NUL_WORD_GLUE")"
run_json "NUL-B1 Bash: a command with \\u0000 -> block"           2 "$(nul_bash "ls${NUL_ESC}x")"
run_json "NUL-B2 Bash: a git commit command with \\u0000 -> block" 2 "$(nul_bash "git commit -m x${NUL_ESC}")"
run_json "NUL-B3 Bash: the text backslash-u0000 (no NUL byte) -> allow" 0 "$(nul_bash 'echo \\u0000')"
run_json "NUL-B4 Bash: plain command -> allow"                    0 "$(nul_bash 'ls -la')"
# A jq that parses the probe and the tool name but gives no answer to the NUL
# question: the command must be refused (no answer is not "no NUL").
JQ_REAL="$(command -v jq)"
nul_fake_jq() {
	local dir rc
	dir="$(tg_make_tmpdir pubguard-nuljq)" || { printf 'FAIL  %-62s (mktemp)\n' "$1" >&2; FAIL=$((FAIL+1)); return; }
	printf '#!/bin/sh\ncase "$*" in *tool_name*|*.pg*) exec "%s" "$@" ;; esac\n%s\n' "$JQ_REAL" "$3" > "$dir/jq"
	chmod 755 "$dir/jq"
	nul_bash 'ls -la' | PATH="$dir:$PATH" bash "$GUARD" >/dev/null 2>&1
	rc=$?
	tg_remove_tmpdir "$dir"
	if [ "$rc" -eq "$2" ]; then printf 'PASS  %-62s (rc=%d)\n' "$1" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$1" "$rc" "$2" >&2; FAIL=$((FAIL+1)); fi
}
nul_fake_jq "NUL-B5 Bash: jq gives no answer to the NUL question (silent) -> block" 2 'exit 0'
nul_fake_jq "NUL-B6 Bash: jq gives a garbage answer to the NUL question -> block"   2 'printf zzz'
nul_fake_jq "NUL-B7 Bash: jq says false (the stand-in works) -> allow"              0 'printf "%s\n" false'
# The local denylist is read with the same bytes: not UTF-8 + an entry -> block.
if [ -n "$UTF8_LOCALE" ]; then
	NUL_DENY="$(mktemp "${TMPDIR:-/tmp}/pubguard-nuldeny.XXXXXX")"
	printf '%s\n' "# c" "SecretHostAlias" > "$NUL_DENY"
	feed_deny_bad_utf8() { printf 'connect \377\376 SecretHostAlias xyz'; }
	feed_deny_bad_utf8 | env LC_ALL="$UTF8_LOCALE" FYD_PUBLISH_DENYLIST="$NUL_DENY" bash "$GUARD" --text >/dev/null 2>&1; rc=$?
	[ "$rc" -eq 1 ] && { printf 'PASS  %-62s (rc=%d)\n' "NUL-U3 denylist entry after bytes that are not UTF-8 -> block" "$rc"; PASS=$((PASS+1)); } \
		|| { printf 'FAIL  %-62s (rc=%d, want 1)\n' "NUL-U3 denylist entry after bytes that are not UTF-8 -> block" "$rc" >&2; FAIL=$((FAIL+1)); }
	rm -f "$NUL_DENY"
fi

echo "== BIN: the added lines of a binary file get the word-hash checks only =="
# Design 5.4 (2026-12-08, the operator's choice A; the rule by the path's extension, the
# chief supervisor's ruling of the same day). The added lines of a file section (one that
# starts with a "diff --git " line) whose b-side path ends in an extension of
# BINARY_PATH_EXTENSIONS are binary: only the word-hash checks and the local denylist
# read them (the shapes -- IPv4/IPv6, phone, email, ntfy topic -- match by chance in the
# bytes of a font). A NUL in the added lines decides nothing: a text file with a NUL in it
# keeps every check. Every added line of any other section keeps all the checks, even in
# a commit that also holds a binary file. A head that cannot be read is text.
# This section is before the SEG section for the same reason as the NUL section.
bin_head_lines() { printf 'diff --git a/%s b/%s\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,2 @@\n' "$1" "$1" "$1"; }
feed_bin_section_clean() { bin_head_lines f.ttf; printf '+\060\000\001\n+clean\n'; }
feed_bin_section() { bin_head_lines f.ttf; printf '+\060\000\001\n+%s\n' "$BIN_PAYLOAD"; }
feed_bin_payload_first() { bin_head_lines f.ttf; printf '+%s\n+\060\000\001\n' "$BIN_PAYLOAD"; }
feed_txt_section() { bin_head_lines y.txt; printf '+one\n+%s\n' "$BIN_PAYLOAD"; }
feed_bin_then_txt() { feed_bin_section_clean; bin_head_lines y.txt; printf '+%s\n' "$BIN_PAYLOAD"; }
feed_txt_then_bin() { bin_head_lines y.txt; printf '+%s\n' "$BIN_PAYLOAD"; feed_bin_section_clean; }
feed_bin_txt_bin() { feed_bin_section_clean; bin_head_lines y.txt; printf '+%s\n' "$BIN_PAYLOAD"; feed_bin_section_clean; }
feed_nohead_nul()  { printf '+\000\000\n+host %s\n' "$BIN_PAYLOAD"; }
feed_prehead_nul() { printf '+\000 host %s\n' "$BIN_PAYLOAD"; feed_bin_section_clean; }
feed_bin_real_shape() {
	local i
	bin_head_lines f.ttf
	for i in 1 2 3 4 5 6 7 8; do printf '+\060\201\377\000\000\001\002\200 %s\n' "$BIN_PAYLOAD"; done
}
bin_case() {
	local name="$1" exp="$2" feed="$3" payload="$4"
	BIN_PAYLOAD="$payload"
	run_feed "$name" "$exp" "$feed" --diff
}
# (a) the word hash still stops a binary line (before and after the NUL line).
bin_case "BIN-a1 binary section: forbidden word -> block"                       1 feed_bin_section "$TEST_WORD"
bin_case "BIN-a2 binary section: forbidden word before the NUL line -> block"   1 feed_bin_payload_first "$TEST_WORD"
bin_case "BIN-a3 binary section: forbidden CJK word -> block"                   1 feed_bin_section "$TEST_CJK"
bin_case "BIN-a4 binary section: clean -> allow"                                0 feed_bin_section "ok"
# (b)+(e) the shapes do not stop a binary line, and do stop the same line in a text section.
for pair in "IPv6:$PUB_IP6" "IPv4:$PUB_IP" "phone:$FAKE_PHONE" "email:$FAKE_EMAIL" "topic:$FAKE_TOPIC"; do
	bin_case "BIN-b-${pair%%:*} ${pair%%:*} in a binary section -> allow"             0 feed_bin_section "${pair#*:}"
	bin_case "BIN-bpre-${pair%%:*} ${pair%%:*} before the NUL line of the section -> allow" 0 feed_bin_payload_first "${pair#*:}"
	bin_case "BIN-e-${pair%%:*} ${pair%%:*} in a text section -> block"               1 feed_txt_section "${pair#*:}"
done
# (c) a text section of the same commit keeps every check, in any order.
bin_case "BIN-c1 binary section, then a text section with an IPv6 -> block"     1 feed_bin_then_txt "$PUB_IP6"
bin_case "BIN-c2 text section with an IPv6, then a binary section -> block"     1 feed_txt_then_bin "$PUB_IP6"
bin_case "BIN-c3 binary, text with an IPv6, binary -> block"                    1 feed_bin_txt_bin "$PUB_IP6"
bin_case "BIN-c4 binary section, then a text section with a phone -> block"     1 feed_bin_then_txt "$FAKE_PHONE"
bin_case "BIN-c5 binary section, then a clean text section -> allow"            0 feed_bin_then_txt "ok"
# (d) a split that cannot be read is text: no head line, or lines before the first head.
bin_case "BIN-d1 no head line: NUL, then a line with an IPv6 -> block"          1 feed_nohead_nul "$PUB_IP6"
bin_case "BIN-d2 a NUL line with an IPv6 before the first head line -> block"   1 feed_prehead_nul "$PUB_IP6"
bin_case "BIN-d3 no head line: NUL, then a clean line -> allow"                 0 feed_nohead_nul "ok"
bin_case "BIN-d4 a binary file with an IPv6 in its bytes (many NUL lines) -> allow" 0 feed_bin_real_shape "$PUB_IP6"
# (h) the kind of file decides, not the bytes: a text extension (or none) with a NUL in it
# keeps every check; the allowlist extensions are binary with or without a NUL.
feed_ext_file() {
	bin_head_lines "$BIN_PATH"
	if [ "$BIN_NUL" = 1 ]; then printf '+\060\000\001\n'; else printf '+\060\001\n'; fi
	printf '+%s\n' "$BIN_PAYLOAD"
}
ext_case() {
	local name="$1" exp="$2" path="$3" nul="$4" payload="$5"
	BIN_PATH="$path"; BIN_NUL="$nul"; BIN_PAYLOAD="$payload"
	run_feed "$name" "$exp" feed_ext_file --diff
}
for ext in ico jpg png sig ttf webp woff2; do
	ext_case "BIN-h1-$ext .$ext with a NUL: an IPv6 -> allow"        0 "f.$ext" 1 "$PUB_IP6"
	ext_case "BIN-h2-$ext .$ext without a NUL: an IPv6 -> allow"     0 "f.$ext" 0 "$PUB_IP6"
	ext_case "BIN-h3-$ext .$ext without a NUL: a forbidden word -> block" 1 "f.$ext" 0 "$TEST_WORD"
done
for path in f.sh f.md f.json f.txt LICENSE dir.d/Makefile; do
	ext_case "BIN-e1 $path with a NUL: an IPv6 -> block"             1 "$path" 1 "$PUB_IP6"
	ext_case "BIN-e2 $path without a NUL: an IPv6 -> block"          1 "$path" 0 "$PUB_IP6"
	ext_case "BIN-e3 $path with a NUL: clean -> allow"               0 "$path" 1 "ok"
done
# (i) how the extension is read: the last dot of the last name, lower-cased, exactly one word of the list.
ext_case "BIN-i1 foo.png.sh (the last dot is sh) with a NUL: an IPv6 -> block" 1 "foo.png.sh" 1 "$PUB_IP6"
ext_case "BIN-i2 foo.sh.png (the last dot is png): an IPv6 -> allow"  0 "foo.sh.png" 1 "$PUB_IP6"
ext_case "BIN-i3 FOO.PNG (upper case reads as png): an IPv6 -> allow" 0 "FOO.PNG" 1 "$PUB_IP6"
ext_case "BIN-i4 Foo.TtF (mixed case reads as ttf): an IPv6 -> allow" 0 "Foo.TtF" 0 "$PUB_IP6"
ext_case "BIN-i5 .png (a name that is only a dot and an extension): an IPv6 -> block" 1 ".png" 1 "$PUB_IP6"
ext_case "BIN-i6 foo. (nothing after the dot): an IPv6 -> block"      1 "foo." 1 "$PUB_IP6"
ext_case "BIN-i7 dir.png/file (the dot is in a directory): an IPv6 -> block" 1 "dir.png/file" 1 "$PUB_IP6"
ext_case "BIN-i8 foo.pngx (a longer word): an IPv6 -> block"          1 "foo.pngx" 1 "$PUB_IP6"
ext_case "BIN-i9 foo.png. (ends in a dot): an IPv6 -> block"          1 "foo.png." 1 "$PUB_IP6"
ext_case "BIN-i10 .hidden.png (a dot file with an extension): an IPv6 -> allow" 0 ".hidden.png" 1 "$PUB_IP6"
# (j) the path: the b side of the head; a "+++" header that disagrees, or a head that cannot be read, is text.
feed_raw_head() {
	printf 'diff --git %s\n--- /dev/null\n+++ %s\n@@ -0,0 +1,2 @@\n+\060\000\001\n+%s\n' "$BIN_HEAD" "$BIN_PLUS" "$BIN_PAYLOAD"
}
raw_case() {
	local name="$1" exp="$2" head="$3" plus="$4" payload="$5"
	BIN_HEAD="$head"; BIN_PLUS="$plus"; BIN_PAYLOAD="$payload"
	run_feed "$name" "$exp" feed_raw_head --diff
}
raw_case "BIN-j1 head and +++ agree on a ttf -> allow"                0 "a/f.ttf b/f.ttf" "b/f.ttf" "$PUB_IP6"
raw_case "BIN-j2 head says ttf, +++ says sh -> block"                 1 "a/f.ttf b/f.ttf" "b/f.sh" "$PUB_IP6"
raw_case "BIN-j3 head says sh, +++ says ttf -> block"                 1 "a/f.sh b/f.sh" "b/f.ttf" "$PUB_IP6"
raw_case "BIN-j4 +++ is /dev/null (a deleted file), head says ttf -> block" 1 "a/f.ttf b/f.ttf" "/dev/null" "$PUB_IP6"
raw_case "BIN-j5 renamed to a ttf (b side) -> allow"                  0 "a/old.sh b/new.ttf" "b/new.ttf" "$PUB_IP6"
raw_case "BIN-j6 renamed from a ttf to an sh (b side) -> block"       1 "a/old.ttf b/new.sh" "b/new.sh" "$PUB_IP6"
raw_case "BIN-j7 a quoted path in the head -> block"                  1 '"a/f.ttf" "b/f.ttf"' "b/f.ttf" "$PUB_IP6"
raw_case "BIN-j8 a space in the path (the head cannot be split) -> block" 1 "a/x y.ttf b/x y.ttf" "b/x y.ttf" "$PUB_IP6"
raw_case "BIN-j9 a backslash in the head -> block"                    1 'a/f\\.ttf b/f\\.ttf' "b/f\\.ttf" "$PUB_IP6"
raw_case "BIN-j10 an unexpected head shape (no a/ b/) -> block"       1 "f.ttf f.ttf" "b/f.ttf" "$PUB_IP6"
raw_case "BIN-j11 a head with three words -> block"                   1 "a/f.ttf b/f.ttf b/g.sh" "b/f.ttf" "$PUB_IP6"
feed_other_head_after_bin() {
	bin_head_lines f.ttf; printf '+\060\000\001\n'
	printf 'diff --cc g.sh\n--- a/g.sh\n+++ b/g.sh\n@@@ -1,1 -1,1 +1,2 @@@\n++host %s\n' "$BIN_PAYLOAD"
}
BIN_PAYLOAD="$PUB_IP6"
run_feed "BIN-j12 a section of another kind of head after a ttf section is text -> block" 1 feed_other_head_after_bin --diff
# (k) a content line that reads like a header ("+++ ..." after the first @@) is not a header.
feed_plusplus_content() { bin_head_lines f.ttf; printf '+\060\000\001\n+++ b/zzz\n+%s\n' "$BIN_PAYLOAD"; }
BIN_PAYLOAD="$PUB_IP6"
run_feed "BIN-k1 a ttf with a content line that reads +++ b/zzz is still binary -> allow" 0 feed_plusplus_content --diff
# (l) after the first @@ a content line that starts with "++" reads +++ in a diff: it is an
# added line like any other (a section of text gets every check; a binary section the word
# checks only). Only a +++ line BEFORE the first @@ is a header.
hunkplus_head() { printf 'diff --git a/%s b/%s\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,2 @@\n' "$1" "$1" "$1"; }
feed_hunkplus_txt()  { hunkplus_head x.md;  printf '+ok\n+++ host %s\n' "$BIN_PAYLOAD"; }
feed_hunkplus_bin()  { hunkplus_head x.ttf; printf '+ok\n+++ host %s\n' "$BIN_PAYLOAD"; }
feed_hunkplus_two() { hunkplus_head x.md; printf '+ok\n+++ b/y.md\n'; printf 'diff --git a/y.png b/y.png\n--- /dev/null\n+++ b/y.png\n@@ -0,0 +1 @@\n+%s\n' "$BIN_PAYLOAD"; }
feed_prehunk_plus()  { printf 'diff --git a/x.md b/x.md\n--- /dev/null\n+++ b/x.md\n+++ host %s\n@@ -0,0 +1 @@\n+ok\n' "$BIN_PAYLOAD"; }
feed_hunkplus_badhead2() { hunkplus_head x.md; printf "+ok\n+++ b/y.md\n"; printf "diff --git a/y.png b/y.png\n--- /dev/null\n+++ b/other.sh\n@@ -0,0 +1 @@\n+%s\n" "$BIN_PAYLOAD"; }
bin_case "BIN-l1 text section: +++ line after @@ with a public IPv6 -> block"     1 feed_hunkplus_txt "$PUB_IP6"
bin_case "BIN-l2 text section: +++ line after @@ with a public IPv4 -> block"     1 feed_hunkplus_txt "$PUB_IP"
bin_case "BIN-l3 text section: +++ line after @@ with an email -> block"          1 feed_hunkplus_txt "$FAKE_EMAIL"
bin_case "BIN-l4 text section: +++ line after @@ with a forbidden word -> block"  1 feed_hunkplus_txt "$TEST_WORD"
bin_case "BIN-l5 text section: +++ line after @@, clean -> allow"                 0 feed_hunkplus_txt "ok"
bin_case "BIN-l6 binary section: +++ line after @@ with a forbidden word -> block" 1 feed_hunkplus_bin "$TEST_WORD"
bin_case "BIN-l7 binary section: +++ line after @@ with an IPv6 only -> allow"    0 feed_hunkplus_bin "$PUB_IP6"
bin_case "BIN-l8 two sections: the +++ b/y.md look-alike does not drag the png head (png stays binary) -> allow" 0 feed_hunkplus_two "$PUB_IP6"
bin_case "BIN-l9 two sections: the png section still gets the word check -> block" 1 feed_hunkplus_two "$TEST_WORD"
bin_case "BIN-l10 a +++ line BEFORE the first @@ is a header, not an added line -> allow" 0 feed_prehunk_plus "$PUB_IP6"
bin_case "BIN-l11 two sections: the 2nd head is read after a +++ look-alike in the 1st (png vs sh path -> text) -> block" 1 feed_hunkplus_badhead2 "$PUB_IP6"
# The split is the guard's own step: a perl that gives no answer for it (while the scanner
# works) must stop the diff, never let it through as "nothing to scan".
BIN_PERL_REAL="$(command -v perl)"
bin_fake_perl() {
	local dir rc
	dir="$(tg_make_tmpdir pubguard-binperl)" || { printf 'FAIL  %-62s (mktemp)\n' "$1" >&2; FAIL=$((FAIL+1)); return; }
	printf '#!/bin/sh\ncase "$1" in -MDigest*) exec "%s" "$@" ;; esac\n%s\n' "$BIN_PERL_REAL" "$3" > "$dir/perl"
	chmod 755 "$dir/perl"
	feed_bin_section_clean | PATH="$dir:$PATH" bash "$GUARD" --diff >/dev/null 2>&1
	rc=$?
	tg_remove_tmpdir "$dir"
	if [ "$rc" -eq "$2" ]; then printf 'PASS  %-62s (rc=%d)\n' "$1" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want %d)\n' "$1" "$rc" "$2" >&2; FAIL=$((FAIL+1)); fi
}
bin_fake_perl "BIN-g1 the split gives no answer (silent) -> block"       1 'exit 0'
bin_fake_perl "BIN-g2 the split gives a garbage answer -> block"         1 'printf zzz'
bin_fake_perl "BIN-g3 the split works (the stand-in runs the real perl) -> allow" 0 'exec "'"$BIN_PERL_REAL"'" "$@"'
# The local denylist reads the binary lines too.
BIN_DENY="$(mktemp "${TMPDIR:-/tmp}/pubguard-bindeny.XXXXXX")" && [ -n "$BIN_DENY" ] || { echo "FATAL: mktemp" >&2; exit 1; }
printf '%s\n' "# c" "SecretHostAlias" > "$BIN_DENY"
BIN_PAYLOAD="connect SecretHostAlias xyz"
feed_bin_section | env FYD_PUBLISH_DENYLIST="$BIN_DENY" bash "$GUARD" --diff >/dev/null 2>&1; rc=$?
[ "$rc" -eq 1 ] && { printf 'PASS  %-62s (rc=%d)\n' "BIN-f1 binary section: a denylist entry -> block" "$rc"; PASS=$((PASS+1)); } \
	|| { printf 'FAIL  %-62s (rc=%d, want 1)\n' "BIN-f1 binary section: a denylist entry -> block" "$rc" >&2; FAIL=$((FAIL+1)); }
rm -f "$BIN_DENY"

echo "== GATE: a command that touches git's hook or the gate's state is refused =="
# Design 5.3 (2026-12-08). A Bash command whose text holds one of the GATE_STATE_WORDS
# (hooksPath, git_config, --config-env, include.path, includeIf, metal.prepush) is refused
# whether or not it has a git commit|push in it, and before any allowance (a heredoc body,
# a quoted message) is looked at. The text is read three ways: lower-cased; with \ ' "
# removed; and as shell words joined by a space. Without perl the lower-cased text is
# still read by bash. A Write/Edit that merely documents the word is not refused (P4).
# One gate_case per line: tests/publish-guard/test-publish-guard-regression.sh reads
# the gate_case lines of this section mechanically (names GATE-*), so each stays on one line.
GATE_NL=$'\n'
gate_case() {
	local name="$1" exp="$2" cmd="$3"
	run_json "$name" "$exp" "$(jq -nc --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}')"
}
echo "-- design 3.2 item 2: the six forms main lets through --"
gate_case "GATE-A1 -c core.hooksPath=/dev/null commit -> block"       2 'git -c core.hooksPath=/dev/null commit -m a'
gate_case "GATE-A2 -c core.hookspath=<dir> push -> block"             2 'git -c core.hookspath=/nonexistent-gate-dir/x push origin main'
gate_case "GATE-A3 config core.hooksPath; commit -> block"            2 'git config core.hooksPath /dev/null; git commit -m a'
gate_case "GATE-A4 GIT_CONFIG_COUNT/KEY/VALUE env -> block"           2 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m a'
gate_case "GATE-A5 --config-env=core.hooksPath=HP commit -> block"    2 'git --config-env=core.hooksPath=HP commit -m a'
gate_case "GATE-A6 -c core.hooksPath= (empty value) commit -> block"  2 'git -c core.hooksPath= commit -m a'
gate_case "GATE-A7 config core.hooksPath with no commit at all -> block" 2 'git config core.hooksPath /dev/null'
gate_case "GATE-A8 GIT_CONFIG env with a key that is not hooksPath -> block" 2 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.pager GIT_CONFIG_VALUE_0=x git status'
echo "-- include.path / includeIf --"
gate_case "GATE-B1 config include.path -> block"                      2 'git config include.path x'
gate_case "GATE-B2 -c includeIf.gitdir:x.path=y status -> block"      2 'git -c includeIf.gitdir:x.path=y status'
gate_case "GATE-B3 --config-env with a key that is not hooksPath -> block" 2 'git --config-env=core.pager=PAGER status'
echo "-- metal.prepush (the pin and the approval record) --"
gate_case "GATE-C1 config --get metal.prepush.approved -> block"      2 'git config --get metal.prepush.approved'
gate_case "GATE-C2 config --local --add metal.prepush.approved -> block" 2 'git config --local --add metal.prepush.approved "a b c"'
echo "-- the word split by quotes or a backslash --"
gate_case "GATE-D1 hooks\"P\"ath -> block"                            2 'git config core.hooks"P"ath /dev/null'
gate_case "GATE-D2 hooks\\Path -> block"                              2 'git config core.hooks\Path /dev/null'
gate_case "GATE-D3 'hooks''Path' -> block"                            2 'git config core.'"'hooks''Path'"' /dev/null'
gate_case "GATE-D4 split word + a quote that never closes (words list is empty) -> block" 2 'git config core.hooks"P"ath /dev/null "'
gate_case "GATE-D5 GIT_CONFIG split by a quote -> block"              2 'GIT_"CONFIG"_COUNT=1 git status'
echo "-- upper and lower case mixed --"
gate_case "GATE-E1 HOOKSPATH -> block"                                2 'git -c core.HOOKSPATH=/dev/null commit -m a'
gate_case "GATE-E2 Git_Config_Count -> block"                         2 'Git_Config_Count=1 git status'
echo "-- inside a quoted message --"
gate_case "GATE-F1 commit message mentioning the word -> block"       2 'git commit -m "hooksPath を直す"'
gate_case "GATE-F2 echo of the word in single quotes -> block"        2 "echo 'metal.prepush'"
echo "-- inside the body of a heredoc the stripper would skip --"
gate_case "GATE-G1 cat >> f <<'EOF' with the word in the body -> block" 2 "cat >> ledger.md <<'EOF'${GATE_NL}note: core.hooksPath was changed${GATE_NL}EOF"
gate_case "GATE-G2 tee f <<\"EOF\" with the word in the body -> block"  2 "tee notes.md <<\"EOF\"${GATE_NL}includeIf here${GATE_NL}EOF"
echo "-- allow: no word, and the words are not a reason to refuse a document --"
gate_case "GATE-H1 ls -> allow"                                       0 'ls'
gate_case "GATE-H2 git status -> allow"                               0 'git status'
gate_case "GATE-H3 plain commit -> allow"                             0 'git commit -m a'
gate_case "GATE-H4 git config of an ordinary key (no underscore) -> allow" 0 'git config --get user.email'
gate_case "GATE-H5 heredoc body without a word -> allow"              0 "cat >> ledger.md <<'EOF'${GATE_NL}all clear${GATE_NL}EOF"
run_json "GATE-H6 Write of a doc that explains the word -> allow (P4)" 0 \
	"$(jq -nc --arg p "${REPO_ROOT}/README.md" --arg c 'core.hooksPath changes where git looks for hooks; git_config env, include.path, includeIf and metal.prepush are the other forms.' '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}')"
run_json "GATE-H7 Edit that explains the word -> allow (P4)" 0 \
	"$(jq -nc --arg p "${REPO_ROOT}/README.md" --arg c 'the hooksPath form' '{tool_name:"Edit",tool_input:{file_path:$p,old_string:"a",new_string:$c}}')"
echo "-- the refusal says what it is (not the --no-verify text) --"
gate_msg_case() {
	local name="$1" err
	err="$(jq -nc --arg c 'git config core.hooksPath /dev/null' '{tool_name:"Bash",tool_input:{command:$c}}' | bash "$GUARD" 2>&1 >/dev/null)"
	case "$err" in
		*"hook and gate state"*) ;;
		*) printf 'FAIL  %-62s (the refusal does not name the gate state)\n' "$name" >&2; FAIL=$((FAIL+1)); return ;;
	esac
	case "$err" in
		*"no-verify"*) printf 'FAIL  %-62s (the refusal reuses the --no-verify text)\n' "$name" >&2; FAIL=$((FAIL+1)) ;;
		*) printf 'PASS  %-62s\n' "$name"; PASS=$((PASS+1)) ;;
	esac
}
gate_msg_case "GATE-M1 the refusal names the hook and gate state, not --no-verify"
echo "-- perl missing or broken: bash still reads the lower-cased text --"
# gate_perl_case <name> <body of a stand-in perl>: the stand-in is first on PATH for one run.
gate_perl_case() {
	local name="$1" body="$2" dir rc
	dir="$(tg_make_tmpdir pubguard-gate)" || { printf 'FAIL  %-62s (mktemp)\n' "$name" >&2; FAIL=$((FAIL+1)); return; }
	printf '%s' "$body" > "$dir/perl"
	chmod 755 "$dir/perl"
	jq -nc --arg c 'git config core.hooksPath /dev/null' '{tool_name:"Bash",tool_input:{command:$c}}' | PATH="$dir:$PATH" bash "$GUARD" >/dev/null 2>&1
	rc=$?
	tg_remove_tmpdir "$dir"
	if [ "$rc" -eq 2 ]; then printf 'PASS  %-62s (rc=%d)\n' "$name" "$rc"; PASS=$((PASS+1))
	else printf 'FAIL  %-62s (rc=%d, want 2)\n' "$name" "$rc" >&2; FAIL=$((FAIL+1)); fi
}
gate_perl_case "GATE-P1 perl exits 0 silently -> block" '#!/bin/sh
exit 0
'
gate_perl_case "GATE-P2 perl says ALLOW and a clear marker -> block" '#!/bin/sh
printf "ALLOWPG_GATE_CLEAR"
'
gate_perl_case "GATE-P3 perl interpreter missing -> block" '#!/bin/sh
exec /nonexistent/perl "$@"
'

echo "== SEG: a short flag belongs to the git commit|push segment it is in =="
# A short flag that sits in a DIFFERENT command of the same line (a grep -nE, a
# git log -n 3, a tail -n 5) is not a hook bypass. The segment judgement applies
# only when every one of four conditions holds (closed quotes; only plain
# characters outside quotes; no git commit|push inside a quoted region; no
# indirect-execution word outside quotes). Any one missing -> the whole-line
# judgement, i.e. the refuse side. P1 (the raw long flag) is never narrowed.
# Every flag below is assembled from DASH_N so this tracked file holds no raw flag.
seg_case() {
	local name="$1" exp="$2" cmd="$3"
	run_json "$name" "$exp" "$(jq -nc --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}')"
}
# Q1: the reported false positives now pass.
seg_case "SEG-Q1a commit; diff | grep -nE (other command's flag) -> allow" 0 "git commit -m \"msg\" ; git diff d5140a3 | grep ${DASH_N}E 'a|b' file"
# A git segment whose second word is a read subcommand (log) with no commit|push and no
# config|pager|alias on the line is skipped like a reader (g-fp2, 2026-12-08): the
# expectation changed from block to allow, same shape as SEG-F1b.
seg_case "SEG-Q1b add && commit && log -n 3 (read-only git segment) -> allow" 0 "git add f && git commit -m \"msg\" && git log --oneline ${DASH_N} 3"
seg_case "SEG-Q1c commit -F f; tail -n 5 -> allow"                          0 "git commit -F msg.txt; tail ${DASH_N} 5 log"
seg_case "SEG-Q1d the flag segment before the commit segment -> allow"      0 "grep ${DASH_N} x f; git commit -m y"
# Q2: a real flag in a git commit|push segment still refuses, in any position.
seg_case "SEG-Q2a commit -n -> block"                                       2 "git commit ${DASH_N}"
seg_case "SEG-Q2b commit -qn -> block"                                      2 "git commit -q${DASH_N#-}"
seg_case "SEG-Q2c commit -nm x -> block"                                    2 "git commit ${DASH_N}m x"
seg_case "SEG-Q2d commit -anm x -> block"                                   2 "git commit -a${DASH_N#-}m x"
seg_case "SEG-Q2e push --no-verify -> block"                                2 "git push ${NOVERIFY_FLAG}"
seg_case "SEG-Q2f push -n -> block"                                         2 "git push ${DASH_N}"
seg_case "SEG-Q2g add && commit -n -m x -> block"                           2 "git add f && git commit ${DASH_N} -m x"
seg_case "SEG-Q2h diff | grep -n x; commit -n -m y -> block"                2 "git diff | grep ${DASH_N} x; git commit ${DASH_N} -m y"
seg_case "SEG-Q2i commit -m x; commit -n -m y -> block"                     2 "git commit -m x; git commit ${DASH_N} -m y"
seg_case "SEG-Q2j commit -m x && other; commit -n (3 segments) -> block"    2 "git commit -m x && ls || git commit ${DASH_N}"
seg_case "SEG-Q2k newline separated, flag on the commit line -> block"      2 "$(printf 'ls\ngit commit %s -m y\nls' "$DASH_N")"
seg_case "SEG-Q2l global option before the subcommand -> block"             2 "ls; git -C /path commit ${DASH_N}"
# Q7: P3 (exact token over shellwords) also works inside a segment.
seg_case "SEG-Q7 diff | grep -n x; commit -'n' -m y -> block"               2 "git diff | grep ${DASH_N} x; git commit -'n' -m y"
seg_case "SEG-Q7b split-quote flag in the commit segment -> block"          2 "ls ${DASH_N}; git commit -m x \"-\"n"
# P1 is never narrowed to a segment: the raw long flag anywhere refuses.
seg_case "SEG-P1 long flag in a non-commit segment -> block"                2 "git commit -m x; ls ${NOVERIFY_FLAG}"
# Q3: a character outside the plain set (outside quotes) -> whole-line judgement.
seg_case "SEG-Q3a function wrapper -> block"                                2 "f(){ git commit \"\$@\"; }; f ${DASH_N}"
seg_case "SEG-Q3b variable outside quotes, then grep -n -> block"             2 "F=x; git commit \$F; grep ${DASH_N} y"
seg_case "SEG-Q3c redirect then grep -n -> block"                           2 "git commit -m x > out; grep ${DASH_N} y"
seg_case "SEG-Q3d command substitution -> block"                            2 "git commit -m x; grep ${DASH_N} \$(pwd)"
seg_case "SEG-Q3e backtick -> block"                                        2 "git commit -m x; grep ${DASH_N} \`pwd\`"
seg_case "SEG-Q3f backslash continuation -> block"                          2 "$(printf 'git commit \\\n%s' "$DASH_N")"
seg_case "SEG-Q3g subshell paren -> block"                                  2 "(git commit -m x); grep ${DASH_N} y"
seg_case "SEG-Q3h glob star -> block"                                       2 "git commit -m x; grep ${DASH_N} *.md"
seg_case "SEG-Q3i heredoc -> block"                                         2 "git commit -m x; cat <<E; grep ${DASH_N} y"
seg_case "SEG-Q3j tilde -> block"                                           2 "git commit -m x; grep ${DASH_N} ~/f"
seg_case "SEG-Q3k non-ASCII outside quotes -> block"                        2 "git commit -m x; grep ${DASH_N} 日本"
# Q4: a git commit|push inside a quoted region -> whole-line judgement.
seg_case "SEG-Q4a quoted git commit then grep -n -> block"                  2 "echo 'git commit'; grep ${DASH_N} y"
seg_case "SEG-Q4b double-quoted git push then tail -n -> block"             2 "echo \"git push\"; tail ${DASH_N} 5 f"
# Q5: an indirect-execution word outside quotes -> whole-line judgement.
for w in eval alias exec xargs source function env command sudo bash sh zsh; do
	seg_case "SEG-Q5 word '$w' present -> block"                            2 "git commit -m x; $w grep ${DASH_N} y"
done
seg_case "SEG-Q5b indirect word glued from quotes -> block"                 2 "git commit -m x; \"ev\"al grep ${DASH_N} y"
seg_case "SEG-Q5c indirect word by path -> block"                           2 "git commit -m x; /usr/bin/env grep ${DASH_N} y"
# Q6: unbalanced quotes -> whole-line judgement.
seg_case "SEG-Q6a unbalanced double quote -> block"                         2 "git commit -m x; grep ${DASH_N} \"y"
seg_case "SEG-Q6b unbalanced single quote -> block"                         2 "git commit -m x; grep ${DASH_N} 'y"
# Type A: a real commit segment that does not match the raw git-call pattern
# (quoted words, upper case, 6+ global options) still gets the short-flag check.
seg_case "SEG-A1 quoted git word -> block"                 2 "git commit -m a; \"git\" commit ${DASH_N} -m b"
seg_case "SEG-A2 quoted commit word -> block"              2 "git commit -m a; git \"commit\" ${DASH_N} -m b"
seg_case "SEG-A3 commit split by empty quotes -> block"    2 "git commit -m a; git c''ommit ${DASH_N} -m b"
seg_case "SEG-A4 git split by empty quotes -> block"       2 "git commit -m a; gi''t commit ${DASH_N} -m b"
seg_case "SEG-A5 quoted -C argument -> block"              2 "git commit -m a; git -C 'a b' commit ${DASH_N} -m b"
seg_case "SEG-A6 six global -c options -> block"           2 "git commit -m a; git -c a=b -c c=d -c e=f -c g=h -c i=j -c k=l commit ${DASH_N} -m b"
seg_case "SEG-A7 && then quoted commit -> block"           2 "git commit -m a && git 'commit' ${DASH_N}"
seg_case "SEG-A8 || then quoted commit, glued flag -> block" 2 "git commit -m a || git 'commit' -a${DASH_N#-}m b"
seg_case "SEG-A9 push then split commit -> block"          2 "git push x; git co''mmit ${DASH_N} -m b"
seg_case "SEG-A10 upper-case GIT -> block"                 2 "git commit -m a; GIT commit ${DASH_N} -m b"
seg_case "SEG-A11 commit word in a grep segment -> block (safe side)" 2 "git commit -m a; grep ${DASH_N} commit f"
seg_case "SEG-A12 upper-case COMMIT word -> block"       2 "git commit -m a; git COMMIT ${DASH_N} -m b"
# Type B: an alias / include.path / symlink makes a git segment that has no commit word.
seg_case "SEG-B1 alias x = commit, git x -n -> block"            2 "git commit -m a; git config alias.x commit; git x ${DASH_N} -m b"
seg_case "SEG-B2 alias y = push, git y -n -> block"              2 "git commit -m a; git config alias.y push; git y ${DASH_N}"
seg_case "SEG-B3 alias set in an earlier call, git x -n -> block" 2 "git commit -m a; git x ${DASH_N} -m b"
seg_case "SEG-B4 include.path alias -> block"                    2 "git commit -m a; git -c include.path=/tmp/cfg x ${DASH_N} -m b"
seg_case "SEG-B5 alias plus symlink named q -> block"            2 "git commit -m a; git config alias.x commit; ln -s /usr/bin/git q; ./q x ${DASH_N} -m b"
seg_case "SEG-B6 global alias -> block"                          2 "git commit -m a; git config --global alias.x commit; git x ${DASH_N}"
# Design-room forms: PATH rewrite, printf -v, core.pager.
seg_case "SEG-D1 symlink git as grep + PATH rewrite -> block"    2 "git commit -m a; git config alias.x commit; ln -s /usr/bin/git grep; PATH=.:/usr/bin; grep x -m b ${DASH_N}"
seg_case "SEG-D2 printf -v PATH rewrite -> block"                2 "git commit -m a; printf -v PATH %s .; grep x ${DASH_N}"
seg_case "SEG-D3 core.pager runs git, git log -n -> block"       2 "git commit -m a; git config core.pager 'git x ${DASH_N}'; git log ${DASH_N} 1"
# C5: a segment head outside the allowlist -> whole-line judgement.
seg_case "SEG-C5a sed head -> block"                             2 "git commit -m a; sed ${DASH_N} 1p f"
seg_case "SEG-C5b awk head -> block"                             2 "git commit -m a; awk 1 f ${DASH_N}"
seg_case "SEG-C5c sort head -> block"                            2 "git commit -m a; sort ${DASH_N} f"
seg_case "SEG-C5d rg head -> block"                              2 "git commit -m a; rg ${DASH_N} x f"
seg_case "SEG-C5e ls head -> block"                              2 "git commit -m a; ls ${DASH_N}"
seg_case "SEG-C5f upper-case Grep -> block"                      2 "git commit -m a; Grep ${DASH_N} x f"
seg_case "SEG-C5g path /usr/bin/grep -> block"                   2 "git commit -m a; /usr/bin/grep ${DASH_N} x f"
seg_case "SEG-C5h quoted grep -> block"                          2 "git commit -m a; \"grep\" ${DASH_N} x f"
seg_case "SEG-C5i assignment FOO=1 grep -> block"                2 "git commit -m a; FOO=1 grep ${DASH_N} x f"
# E: an empty segment has no head word -> whole-line judgement.
seg_case "SEG-E1 empty segment by ;; -> block"                   2 "git commit -m a;; grep ${DASH_N} x f"
seg_case "SEG-E2 empty segment by leading ; -> block"            2 "; git commit -m a; grep ${DASH_N} x f"
seg_case "SEG-E3 empty segment by trailing ; -> block"           2 "git commit -m a; grep ${DASH_N} x f;"
seg_case "SEG-E4 empty segment by |& -> block"                   2 "git commit -m a |& grep ${DASH_N} x"
# R: a reading segment whose text has git/commit/push is still judged.
seg_case "SEG-R1 grep pattern commit|push -> block"              2 "git commit -m a; git diff A | grep ${DASH_N}E 'commit|push' f"
seg_case "SEG-R2 grep for GIT -> block"                          2 "git commit -m a; grep ${DASH_N} GIT f"
seg_case "SEG-R3 cat pushed.txt -> block"                        2 "git commit -m a; cat ${DASH_N} pushed.txt"
# C2: characters outside the plain set in a grep segment.
seg_case "SEG-C2a redirect < -> block"                           2 "git commit -m a; grep ${DASH_N} x < f"
seg_case "SEG-C2b question mark glob -> block"                   2 "git commit -m a; grep ${DASH_N} x? f"
seg_case "SEG-C2c bang -> block"                                 2 "git commit -m a; grep ${DASH_N} !x f"
# A raw control character (not tab or newline) collides with the marks the guard uses -> whole line.
seg_case "SEG-C2d raw 0x01 at the end -> block"                  2 "$(printf 'git commit -m a; grep %s x\001' "$DASH_N")"
seg_case "SEG-C2e raw 0x02 at the end -> block"                  2 "$(printf 'git commit -m a; grep %s x\002' "$DASH_N")"
seg_case "SEG-C2f raw CR at the end -> block"                    2 "$(printf 'git commit -m a; grep %s x\r' "$DASH_N")"
# K: reading-only segments after a commit are not a bypass -> allow.
seg_case "SEG-K1 cat -n -> allow"                                0 "git commit -m a; cat ${DASH_N} f"
seg_case "SEG-K2 head -n 3 -> allow"                             0 "git commit -m a; head ${DASH_N} 3 f"
seg_case "SEG-K3 wc | nl -n -> allow"                            0 "git commit -m a; wc -l f | nl ${DASH_N} ln"
seg_case "SEG-K4 echo -n -> allow"                               0 "git commit -m a; echo ${DASH_N} x"
seg_case "SEG-K5 egrep -n -> allow"                              0 "git commit -m a; egrep ${DASH_N} x f"
seg_case "SEG-K6 fgrep -n -> allow"                              0 "git commit -m a; fgrep ${DASH_N} x f"
seg_case "SEG-K7 && tail -n 5 -> allow"                          0 "git commit -m a && tail ${DASH_N} 5 f"
# Unchanged behaviours.
seg_case "SEG-U1 no git commit|push at all -> allow"                        0 "grep ${DASH_N} x f; ls ${DASH_N}"
seg_case "SEG-U2 quoted message mentioning the flag, other segment clean -> allow" 0 "git commit -m \"bash ${DASH_N} check\"; ls"

# F: two narrow additions to the segment judgement (2026-12-08). (i) the word 2>&1
# exactly; (ii) a git segment whose second word is exactly log|status|show|diff|rev-parse
# and whose text has no commit|push. Every other shape stays on the refuse side.
seg_case "SEG-F1a 2>&1 piped to tail -n -> allow"                            0 "git commit -F msg.txt 2>&1 | tail ${DASH_N} 5"
seg_case "SEG-F1b commit && log -n 1 --oneline -> allow"                     0 "git commit -F f && git log ${DASH_N} 1 --oneline"
seg_case "SEG-F1c commit; log -n 1 -> allow"                                 0 "git commit -F f; git log ${DASH_N} 1"
seg_case "SEG-F1d status && diff --stat -> allow"                            0 "git status && git diff --stat"
seg_case "SEG-F1e 2>&1 then && log -n 1 (both types) -> allow"               0 "git commit -F f 2>&1 && git log ${DASH_N} 1"
seg_case "SEG-F1f rev-parse -n and show -n after a commit -> allow"          0 "git commit -F f && git rev-parse ${DASH_N} 1 && git show ${DASH_N} 1"
seg_case "SEG-F1g 2>&1 at the end of a read segment -> allow"                0 "git commit -F f && git log ${DASH_N} 1 2>&1"

echo "== Bash hook-bypass: heredoc bodies are data, not command flags =="
# A heredoc body is text handed to a command, not a command line. A note that
# mentions the bypass flag (a ledger append, a doc) used to be refused as if it
# were `git commit <flag>`. Only the flag detection skips the body; the content
# scan (host identifier / PII) still reads it, and every ambiguous shape falls
# back to "not skipped" (= the old, refusing behaviour).
NL=$'\n'
TAB=$'\t'
CR=$'\r'
HD_NV="$NOVERIFY_FLAG"
HD_N="$DASH_N"
hd_json() { jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }
# a note whose text mentions a real-looking git command with the flag
HD_NOTE="note: run git commit -m x ${HD_NV} later; or git push ${HD_N} too"

echo "-- allow: the flag text lives only in a heredoc body --"
run_json "HD-A1 <<'EOF' body mentions flags -> allow" 0 "$(hd_json "cat >> ledger.md <<'EOF'${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A2 <<\"EOF\" body mentions flags -> allow" 0 "$(hd_json "cat >> ledger.md <<\"EOF\"${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A3 unquoted <<EOF (body is expanded) -> block" 2 "$(hd_json "cat >> ledger.md <<EOF${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A4 unquoted <<-EOF (body is expanded) -> block" 2 "$(hd_json "cat >> ledger.md <<-EOF${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A5 <<-'EOF' body mentions flags -> allow" 0 "$(hd_json "cat >> ledger.md <<-'EOF'${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A6 delimiter word is not EOF (END_X) -> allow" 0 "$(hd_json "cat > doc.md <<'END_X'${NL}${HD_NOTE}${NL}END_X")"
run_json "HD-A7 <<-'EOF' with a tab before the delimiter -> allow" 0 "$(hd_json "cat > doc.md <<-'EOF'${NL}${TAB}${HD_NOTE}${NL}${TAB}EOF")"
# The commands after the delimiter are judged by segment (2026-12-09); a harmless one
# no longer turns the body back into command text. Expectation changed from block.
run_json "HD-A8 harmless command after the delimiter -> allow" 0 "$(hd_json "cat > f <<'EOF'${NL}${HD_NOTE}${NL}EOF${NL}git commit -m ok")"
run_json "HD-A9 quoted delimiter: \$(...) in the body is data -> allow" 0 "$(hd_json "cat > f <<'EOF'${NL}\$(git commit ${HD_NV})${NL}EOF")"
run_json "HD-A10 redirect after the operator on the same line -> allow" 0 "$(hd_json "cat <<'EOF' > f${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A11 tee PATH <<'EOF' -> allow" 0 "$(hd_json "tee notes.md <<'EOF'${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A12 tee -a PATH <<\"EOF\" -> allow" 0 "$(hd_json "tee -a notes.md <<\"EOF\"${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A13 cat <<'EOF' >> PATH -> allow" 0 "$(hd_json "cat <<'EOF' >> ledger.md${NL}${HD_NOTE}${NL}EOF")"
run_json "HD-A14 trailing newline / blank lines after the delimiter -> allow" 0 "$(hd_json "cat >> ledger.md <<'EOF'${NL}${HD_NOTE}${NL}EOF${NL}${NL}")"

echo "-- block: a real flag outside the body, or a shape we cannot be sure of --"
run_json "HD-B1 real flag on a line after the heredoc -> block" 2 "$(hd_json "cat <<'EOF' > f${NL}x${NL}EOF${NL}git commit ${HD_N}")"
run_json "HD-B2 real push flag after the heredoc -> block" 2 "$(hd_json "cat <<'EOF' > f${NL}x${NL}EOF${NL}git push origin main ${HD_NV}")"
run_json "HD-B3 real flag before the heredoc -> block" 2 "$(hd_json "git commit ${HD_NV} -F - <<'EOF'${NL}msg${NL}EOF")"
run_json "HD-B4 real flag on the operator line -> block" 2 "$(hd_json "cat <<'EOF'; git commit ${HD_NV}${NL}x${NL}EOF")"
run_json "HD-B5 text after the delimiter on its line (not a delimiter) -> block" 2 "$(hd_json "cat <<'EOF' > f${NL}x${NL}EOF; git commit ${HD_NV}")"
run_json "HD-B6 unclosed heredoc (no delimiter line) -> block" 2 "$(hd_json "cat <<'EOF' > f${NL}git commit -m x ${HD_NV}")"
run_json "HD-B7 here-string is not a heredoc -> block" 2 "$(hd_json "cat <<<EOF${NL}git commit -m x ${HD_NV}${NL}EOF")"
run_json "HD-B8 here-string carrying the flag -> block" 2 "$(hd_json "git commit -m x <<< ${HD_NV}")"
run_json "HD-B9 operator inside quotes is not a heredoc -> block" 2 "$(hd_json "echo '<<X y'${NL}git commit -m a ${HD_NV}${NL}X")"
run_json "HD-B10 body has a line that only resembles the delimiter -> block" 2 "$(hd_json "cat <<EOF${NL}git commit ${HD_N}${NL}EOFX${NL}EOF")"
run_json "HD-B11 body fed to a shell is executed -> block" 2 "$(hd_json "bash <<'EOF'${NL}git commit -m x ${HD_NV}${NL}EOF")"
run_json "HD-B12 unquoted body with \$(...) is executed -> block" 2 "$(hd_json "cat <<EOF${NL}\$(git commit ${HD_NV})${NL}EOF")"
run_json "HD-B13 two heredocs on one line -> block" 2 "$(hd_json "cat <<A <<B${NL}git commit ${HD_NV}${NL}A${NL}B")"
run_json "HD-B14 <<-, delimiter with a leading space (not tabs) -> block" 2 "$(hd_json "cat <<-EOF${NL}git commit ${HD_NV}${NL} EOF")"
run_json "HD-B15 operator in a comment is not a heredoc -> block" 2 "$(hd_json "# note <<EOF${NL}git commit ${HD_NV}${NL}EOF")"
run_json "HD-B16 operator line continues with a backslash -> block" 2 "$(hd_json "cat <<'EOF' \\${NL}; git commit ${HD_NV}${NL}x${NL}EOF")"
run_json "HD-B17 mixed-quote delimiter E\"OF\" (real delimiter is EOF) -> block" 2 "$(hd_json "cat <<E\"OF\"${NL}git commit ${HD_NV}${NL}E${NL}EOF")"
# Forms whose body a real shell EXECUTES (reviewer's 12 probes + 2): all must stay refused.
run_json "HD-B18 pipe continues on the line after the delimiter (| sh)" 2 "$(hd_json "cat <<'EOF' |${NL}git commit -m x ${HD_N}${NL}EOF${NL}sh")"
run_json "HD-B19 previous line is bash with a backslash" 2 "$(hd_json "bash \\${NL}<<'EOF'${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B20 command substitution runs the output" 2 "$(hd_json "\$(cat <<'EOF'${NL}git commit -m x ${HD_N}${NL}EOF${NL})")"
run_json "HD-B21 variable assigned then executed" 2 "$(hd_json "c=\$(cat <<'EOF'${NL}git commit -m x ${HD_N}${NL}EOF${NL}); \$c")"
run_json "HD-B22 pipe to \$SHELL" 2 "$(hd_json "cat <<'EOF' | \$SHELL${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B23 pipe to tcsh" 2 "$(hd_json "cat <<'EOF' | tcsh${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B24 group command piped to sh" 2 "$(hd_json "{ cat <<'EOF'${NL}git commit -m x ${HD_N}${NL}EOF${NL}} | sh")"
run_json "HD-B25 file written then sourced" 2 "$(hd_json "cat > p.sh <<'EOF'${NL}git commit -m x ${HD_N}${NL}EOF${NL}. ./p.sh")"
run_json "HD-B26 file written then run with bash" 2 "$(hd_json "cat > p.txt <<'EOF'${NL}git commit -m x ${HD_N}${NL}EOF${NL}bash p.txt")"
run_json "HD-B27 pipe into a while-read executor" 2 "$(hd_json "cat <<'EOF' | while read -r a b c d e; do \$a \$b \$c \$d \$e; done${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B28 pipe into awk system()" 2 "$(hd_json "cat <<'EOF' | awk '{system(\$0)}'${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B29 escaped operator is not a heredoc" 2 "$(hd_json "echo \\<<EOF${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B30 arithmetic shift is not a heredoc" 2 "$(hd_json "echo \$((x<<EOF))${NL}git commit -m x ${HD_N}${NL}EOF")"
run_json "HD-B31 carriage return after the delimiter" 2 "$(hd_json "cat <<'EOF'${CR}${NL}git commit -m x ${HD_N}${NL}EOF${CR}")"
run_json "HD-B32 long flag, pipe to sh on the next line" 2 "$(hd_json "cat <<'EOF' |${NL}git commit -m x ${HD_NV}${NL}EOF${NL}sh")"
run_json "HD-B33 command after a closed heredoc (and an operator) " 2 "$(hd_json "cat >> f <<'EOF'${NL}x${NL}EOF${NL}echo done && git push ${HD_N}")"
run_json "HD-B34 quoted delimiter, body has a lookalike line (EOFX)" 2 "$(hd_json "cat > f <<'EOF'${NL}git commit ${HD_N}${NL}EOFX${NL}EOF")"
run_json "HD-B35 other command with a redirect reads the body (bash > f)" 2 "$(hd_json "bash > f <<'EOF'${NL}git commit -m x ${HD_NV}${NL}EOF")"
run_json "HD-B36 pipe on the operator line (cat > f <<'EOF' | sh)" 2 "$(hd_json "cat > f <<'EOF' | sh${NL}git commit -m x ${HD_NV}${NL}EOF")"
run_json "HD-B37 carriage return on the operator line" 2 "$(hd_json "cat > f <<'EOF'${CR}${NL}git commit -m x ${HD_NV}${NL}EOF")"
run_json "HD-B38 lookalike delimiter line and nothing after it (unclosed)" 2 "$(hd_json "cat > f <<'EOF'${NL}git commit ${HD_N}${NL}EOFX${NL}")"

echo "-- the content scan (host identifier / PII) still reads heredoc bodies --"
run_text "HD-C1 forbidden word inside a heredoc body -> block" 1 --text "cat >> ledger.md <<'EOF'${NL}signed by ${TEST_WORD}${NL}EOF"
run_text "HD-C2 public IPv4 inside a heredoc body -> block" 1 --text "cat >> ledger.md <<'EOF'${NL}host ${PUB_IP}${NL}EOF"
run_text "HD-C3 phone inside a <<- heredoc body -> block" 1 --text "cat >> ledger.md <<-'EOF'${NL}${TAB}${FAKE_PHONE}${NL}${TAB}EOF"
run_text "HD-C4 heredoc with clean body -> allow" 0 --text "cat >> ledger.md <<'EOF'${NL}all clear${NL}EOF"

echo "== SCOPE: quoted heredoc bodies of cat/tee/git are data; bash -n <path> is a syntax check =="
# 2026-12-09: a quoted-delimiter heredoc whose segment head is cat, tee or git has its body
# taken out before the segment judgement (the rest of the line is still judged); a segment
# that is exactly `bash -n <path>` runs nothing; P1 is looked at in the judged segments
# only. Every other shape is judged on the raw command as a whole line.
# (This section stays inside the heredoc section's range: the regression net and the
# heredoc mutation net read it through hd_json.)
echo "-- allow: the false positives of 2026-12-09 --"
run_json "SCOPE-P1 heredoc writes a script with commit lines, then bash -n it -> allow" 0 "$(hd_json "cat > /w/t/run.sh <<'EOF'${NL}set -u${NL}git -C /w/t commit -am \"x\"${NL}git -C /w/t commit ${HD_N} -m y${NL}EOF${NL}bash ${HD_N} /w/t/run.sh")"
run_json "SCOPE-P2 heredoc writes a brief mentioning commit and grep -n -> allow" 0 "$(hd_json "cat > /w/brief.md <<'EOF'${NL}commit with git -C /w/t commit -F msg${NL}find lines with grep ${HD_N} x f${NL}EOF")"
run_json "SCOPE-P3 brief heredoc followed by && shasum -> allow" 0 "$(hd_json "cat > /w/brief.md <<'EOF' && shasum -a 256 /w/brief.md${NL}git -C /w/t commit${NL}grep ${HD_N} x f${NL}EOF")"
run_json "SCOPE-P4 add && commit -F - with a heredoc message naming both flags -> allow" 0 "$(hd_json "git -C /w/t add a b && git -C /w/t commit -F - <<'EOF'${NL}fix: check with bash ${HD_N} s.sh; never ${HD_NV}${NL}EOF")"
run_json "SCOPE-P5 commit -m msg; bash -n path -> allow" 0 "$(hd_json "git -C /w/t commit -m \"msg\"; bash ${HD_N} /w/t/s.sh")"
run_json "SCOPE-P6 commit -m a; bash -n s.sh -> allow" 0 "$(hd_json "git commit -m a; bash ${HD_N} s.sh")"
run_json "SCOPE-P7 heredoc body naming commit -n, cat write only -> allow" 0 "$(hd_json "cat > f <<'EOF'${NL}git commit ${HD_N}${NL}EOF")"
run_json "SCOPE-P8 commit -F - <<\"EOF\" message naming -n -> allow" 0 "$(hd_json "git commit -F - <<\"EOF\"${NL}run bash ${HD_N} first${NL}EOF")"
run_json "SCOPE-P9 tee -a heredoc then bash -n on the next line -> allow" 0 "$(hd_json "tee -a s.sh <<'EOF'${NL}git commit ${HD_N} -m x${NL}EOF${NL}bash ${HD_N} s.sh")"
echo "-- block: real bypasses (one by one) --"
run_json "SCOPE-R1 commit -n -m a -> block" 2 "$(hd_json "git commit ${HD_N} -m a")"
run_json "SCOPE-R2 commit -nm a -> block" 2 "$(hd_json "git commit ${HD_N}m a")"
run_json "SCOPE-R3 commit -m a '-n' -> block" 2 "$(hd_json "git commit -m a '${HD_N}'")"
run_json "SCOPE-R4 commit -m a \"-n\" -> block" 2 "$(hd_json "git commit -m a \"${HD_N}\"")"
run_json "SCOPE-R5 long flag -> block" 2 "$(hd_json "git commit ${HD_NV} -m a")"
run_json "SCOPE-R6 -C dir commit -am m -n -> block" 2 "$(hd_json "git -C /a/b commit -am m ${HD_N}")"
run_json "GATE-SC1 -c core.hooksPath commit -> block (gate word)" 2 "$(hd_json "git -c core.hooksPath=/dev/null commit -m a")"
run_json "SCOPE-R8 eval of a quoted commit -n -> block" 2 "$(hd_json "eval \"git commit ${HD_N} -m a\"")"
run_json "SCOPE-R9 bash -c of a quoted commit -n -> block" 2 "$(hd_json "bash -c \"git commit ${HD_N} -m a\"")"
run_json "SCOPE-R10 commit -m a \$(echo -n) -> block" 2 "$(hd_json "git commit -m a \$(echo ${HD_N})")"
run_json "SCOPE-R11 real commit -n after a closed heredoc -> block" 2 "$(hd_json "cat > f <<'EOF'${NL}x${NL}EOF${NL}git commit ${HD_N} -m a")"
run_json "SCOPE-R12 bash <<'EOF' body with commit -n -> block" 2 "$(hd_json "bash <<'EOF'${NL}git commit ${HD_N} -m a${NL}EOF")"
run_json "SCOPE-R13 unquoted heredoc with \$(commit -n) -> block" 2 "$(hd_json "cat > f <<EOF${NL}\$(git commit ${HD_N} -m a)${NL}EOF")"
run_json "SCOPE-R14 heredoc with no delimiter line, commit -n -> block" 2 "$(hd_json "cat > f <<'EOF'${NL}git commit ${HD_N} -m a")"
run_json "SCOPE-R15 commit; bash -n s.sh -c x -> block" 2 "$(hd_json "git commit -m a; bash ${HD_N} s.sh -c x")"
run_json "SCOPE-R16 commit; bash -nx s.sh -> block" 2 "$(hd_json "git commit -m a; bash ${HD_N}x s.sh")"
run_json "SCOPE-R17 commit; sh -n s.sh -> block" 2 "$(hd_json "git commit -m a; sh ${HD_N} s.sh")"
run_json "SCOPE-R18 commit; bash s.sh -n -> block" 2 "$(hd_json "git commit -m a; bash s.sh ${HD_N}")"
run_json "SCOPE-R19 -C dir commit, long flag glued to a value (P1 only) -> block" 2 "$(hd_json "git -C /a/b commit ${HD_NV}=x -m a")"
run_json "SCOPE-R20 commit; bash -n -- s.sh -> block" 2 "$(hd_json "git commit -m a; bash ${HD_N} -- s.sh")"
run_json "SCOPE-R21 commit -n -F - with a heredoc message -> block" 2 "$(hd_json "git commit ${HD_N} -F - <<'EOF'${NL}msg${NL}EOF")"
run_json "SCOPE-R22 tee to a \$ target, body commit -n -> block" 2 "$(hd_json "tee \$F <<'EOF'${NL}git commit ${HD_N} -m a${NL}EOF")"
run_json "SCOPE-R23 cat <<'EOF' >&2, body commit -n -> block" 2 "$(hd_json "cat <<'EOF' >&2${NL}git commit ${HD_N} -m a${NL}EOF")"
run_json "SCOPE-R24 two heredocs in one segment, body commit -n -> block" 2 "$(hd_json "cat <<'A' <<'B'${NL}git commit ${HD_N}${NL}A${NL}B")"
run_json "SCOPE-R25 python3 <<'EOF' body with commit -n -> block" 2 "$(hd_json "python3 <<'EOF'${NL}git commit ${HD_N} -m a${NL}EOF")"
run_json "SCOPE-R26 text after a cat write on its line (\$(commit -n)) -> block" 2 "$(hd_json "cat > f <<'EOF' \$(git commit ${HD_N} -m a)${NL}x${NL}EOF")"
run_json "SCOPE-R27 -n after the operator of a git heredoc -> block" 2 "$(hd_json "git commit -F - <<'EOF' ${HD_N}${NL}msg${NL}EOF")"

echo "== shared state =="
# The one file this suite can damage for EVERY OTHER checkout of the repository
# is .git/info/exclude, which lives in the common git dir shared by all
# worktrees. Nothing in this suite writes to it any more (see the gitignore-skip
# section), and this turns that from a claim into a check — including against a
# future case that reintroduces the write without noticing what it is touching.
if [ -f "$SHARED_EXCL" ]; then SHARED_EXCL_SHA1="$(shasum < "$SHARED_EXCL")"; else SHARED_EXCL_SHA1="ABSENT"; fi
# A path that never resolved would compare ABSENT to ABSENT and report a pass
# having watched nothing, so resolution is checked before the comparison is
# allowed to mean anything.
if [ -z "$SHARED_EXCL" ] || [ ! -d "$(dirname "$SHARED_EXCL")" ]; then
	printf 'FAIL  %-62s (%s)\n' "S-1 the shared info/exclude is byte-identical after the run" "path did not resolve: '${SHARED_EXCL}' — the comparison would be vacuous" >&2; FAIL=$((FAIL+1))
elif [ "$SHARED_EXCL_SHA1" = "$SHARED_EXCL_SHA0" ]; then
	printf 'PASS  %-62s\n' "S-1 the shared info/exclude is byte-identical after the run"; PASS=$((PASS+1))
else
	printf 'FAIL  %-62s (%s -> %s)\n' "S-1 the shared info/exclude is byte-identical after the run" "$SHARED_EXCL_SHA0" "$SHARED_EXCL_SHA1" >&2; FAIL=$((FAIL+1))
fi

echo
echo "----------------------------------------"
if [ "$SKIP" -gt 0 ]; then
	echo "test-publish-guard.sh summary: PASS=$PASS  FAIL=$FAIL  SKIP=$SKIP"
else
	echo "test-publish-guard.sh summary: PASS=$PASS  FAIL=$FAIL"
fi
if [ "$FAIL" -gt 0 ]; then echo "RESULT: FAIL"; exit 1; fi
echo "RESULT: PASS"
exit 0
