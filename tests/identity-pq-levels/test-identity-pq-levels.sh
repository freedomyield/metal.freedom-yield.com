#!/usr/bin/env bash
# test-identity-pq-levels.sh — scripts/check-identity-pq.sh accepts the three
# ML-DSA levels (ML-DSA-44 / 65 / 87) when, and only when, declaration, key,
# file names and fingerprint agree; OpenSSL itself agrees with Wycheproof.
# Spec: docs/superpowers/specs/2026-12-08-identity-mldsa-all-levels-design.md §7.
#   L1 every accepted level passes          L5 OpenSSL vs the Wycheproof subset
#   L2 declaration x key mismatches fail    L6 a signature made under another
#   L4 declaration vs file name / URL fail     context fails
#   T0 the extractor script stops on a bad  L7 schema enum == accepted set
#      original / an over-size subset
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — throwaway keys only, no broadcast.
# Needs OpenSSL >= 3.5, jq, xxd (FY_REQUIRE_PQ=1 turns a missing one into FAIL).
set -u
REPO_SRC="$(cd "$(dirname "$0")/../.." && pwd)"
CHECK="${REPO_SRC}/scripts/check-identity-pq.sh"
LEVELS_DIR="${REPO_SRC}/tests/identity-pq-levels"
subset_path="${LEVELS_DIR}/fixtures/wycheproof-mldsa-verify-subset.json"
extract_script_path="${LEVELS_DIR}/extract-wycheproof-subset.sh"
schema_path="${REPO_SRC}/public/api/identity.schema.v2.json"
example_path="${REPO_SRC}/public/api/identity.example.json"
. "${REPO_SRC}/tests/lib/pq-test-key.sh"
PASS=0; FAIL=0
. "${REPO_SRC}/tests/lib/assert.sh"
skip_pass() { echo "SKIP: $1"; echo "RESULT: PASS"; exit 0; }
fy_pq_prereq_or_skip skip_pass
for needed_tool in jq xxd; do
	command -v "$needed_tool" >/dev/null 2>&1 || { echo "FATAL: $needed_tool missing" >&2; exit 1; }
done
OSSL="$(fyipq__resolve_openssl)"
# mktemp -t ignores $TMPDIR on macOS: build the template from $TMPDIR (same form as tests/publish-guard).
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
WORK="$(mktemp -d "${TMP_BASE}/fya-pq-levels.XXXXXX")"
[ -n "$WORK" ] && [ -d "$WORK" ] || { echo "FATAL: mktemp -d returned nothing" >&2; exit 1; }
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

# The three levels, as literals ON PURPOSE: looping over the library's own
# FYIPQ_ACCEPTED_ALGORITHMS would let a level removed from the library silently
# shrink every loop below and still pass. L0 compares the library with this.
test_levels="ML-DSA-44 ML-DSA-65 ML-DSA-87"
# The same levels as Wycheproof numbers (its file names; the extractor's list).
test_level_numbers="44 65 87"

# One throwaway master key per level, made once, at top level (a failure stops the run).
for level in $test_levels; do
	mkdir -p "${WORK}/keys/${level}"; chmod 700 "${WORK}/keys/${level}"
	fy_pq_make_master "${WORK}/keys/${level}" "$level" || { echo "FATAL: cannot make a ${level} key" >&2; exit 1; }
done
master_dir_for() { printf '%s\n' "${WORK}/keys/$1"; }

# build_fake_repo <repo> <declared> <key_level> <file_level> <url_level> <context>
# A fake repo whose manifest declares <declared>, whose key is a <key_level>
# key, whose files are named for <file_level>, whose manifest URLs are made for
# <url_level>, and whose signature is made under <context>.
build_fake_repo() {
	local repo="$1" declared="$2" key_level="$3" file_level="$4" url_level="$5" context="$6"
	local master pub_rel sig_rel fingerprint
	master="$(master_dir_for "$key_level")/master.pem"
	pub_rel="$(fyipq__pub_rel_for "$file_level")"; sig_rel="$(fyipq__sig_rel_for "$file_level")"
	rm -rf "$repo"; mkdir -p "$repo/public/api" "$repo/public/.well-known"
	"$OSSL" pkey -in "$master" -pubout -out "$repo/$pub_rel" </dev/null
	fingerprint="$(fyipq__pub_fingerprint "$repo/$pub_rel")"
	jq -n --arg a "$declared" --arg s "$FYIPQ_STANDARD" --arg c "$FYIPQ_CONTEXT" \
		--arg pu "$(fyipq__pub_url_for "$url_level")" --arg su "$(fyipq__sig_url_for "$url_level")" \
		--arg fp "$fingerprint" --arg m "$FYIPQ_MIN_OPENSSL" \
		'{schema_version:2, verification:{}, verification_pq:{algorithm:$a, standard:$s, context_string:$c,
		  pubkey_url:$pu, pubkey_fingerprint:$fp, signature_url:$su, method:"openssl pkeyutl -verify ...",
		  minimum_openssl_version:$m}}' > "$repo/public/api/identity.json"
	"$OSSL" pkeyutl -sign -inkey "$master" -rawin -in "$repo/public/api/identity.json" \
		-pkeyopt "context-string:${context}" -out "$repo/$sig_rel" </dev/null
}

# run_check <repo> — sets check_rc and check_out
run_check() { check_out="$(FYD_REPO_ROOT="$1" bash "$CHECK" --require-sig-verify 2>&1)"; check_rc=$?; }

# expect_check <name> <want_rc> [<needle>] — needle must appear in the output
expect_check() {
	if [ "$check_rc" != "$2" ]; then t_fail "$1" "want rc=$2 got rc=$check_rc: $check_out"; return 0; fi
	if [ -n "${3:-}" ]; then
		case "$check_out" in *"$3"*) ;; *) t_fail "$1" "output lacks '$3': $check_out"; return 0 ;; esac
	fi
	t_pass "$1 (rc=$check_rc)"
}

fake_repo="${WORK}/repo"
# The context the identity is signed under, as a literal ON PURPOSE: reading it
# from the library would let a changed library constant sign and verify under
# the same wrong value and pass (L6 uses another literal).
signing_context="freedom-yield/validator-identity"

# ---------------------------------------------------------------------------
# L0 the library accepts exactly these three levels (the literal above)
# ---------------------------------------------------------------------------
test_l0_library_set() {
	if [ "$FYIPQ_ACCEPTED_ALGORITHMS" = "$test_levels" ]; then t_pass "L0 FYIPQ_ACCEPTED_ALGORITHMS is exactly '${test_levels}'"
	else t_fail "L0 FYIPQ_ACCEPTED_ALGORITHMS is '${FYIPQ_ACCEPTED_ALGORITHMS}', expected '${test_levels}'"; fi
	if [ "$FYIPQ_SIGNING_ALGORITHM" = "ML-DSA-87" ]; then t_pass "L0 FYIPQ_SIGNING_ALGORITHM is ML-DSA-87"
	else t_fail "L0 FYIPQ_SIGNING_ALGORITHM is '${FYIPQ_SIGNING_ALGORITHM}', expected ML-DSA-87"; fi
}

# ---------------------------------------------------------------------------
# L1 every accepted level passes when all four things agree (P1)
# ---------------------------------------------------------------------------
test_l1_every_level_passes() {
	local level
	for level in $test_levels; do
		build_fake_repo "$fake_repo" "$level" "$level" "$level" "$level" "$signing_context"
		run_check "$fake_repo"
		expect_check "L1 ${level} identity passes" 0 "OK: schema_version 2, ${level} identity checks passed"
	done
}

# ---------------------------------------------------------------------------
# L2 declared level x key level: every mismatch fails (P2)
# ---------------------------------------------------------------------------
test_l2_declaration_vs_key() {
	local declared key_level
	for declared in $test_levels; do
		for key_level in $test_levels; do
			[ "$declared" = "$key_level" ] && continue
			build_fake_repo "$fake_repo" "$declared" "$key_level" "$declared" "$declared" "$signing_context"
			run_check "$fake_repo"
			expect_check "L2 declared ${declared}, key ${key_level}" 3 "is a '${key_level}' key, expected '${declared}'"
		done
	done
}

# ---------------------------------------------------------------------------
# L4 declaration vs file name / URL: every mismatch fails (P4)
# ---------------------------------------------------------------------------
test_l4_declaration_vs_names() {
	local declared other
	for declared in $test_levels; do
		for other in $test_levels; do
			[ "$declared" = "$other" ] && continue
			# files and URLs both made for the other level (key matches the declaration)
			build_fake_repo "$fake_repo" "$declared" "$declared" "$other" "$other" "$signing_context"
			run_check "$fake_repo"
			expect_check "L4 declared ${declared}, files+URLs of ${other}" 3
			# only the URLs in the manifest name the other level; files match the declaration
			build_fake_repo "$fake_repo" "$declared" "$declared" "$declared" "$other" "$signing_context"
			run_check "$fake_repo"
			expect_check "L4 declared ${declared}, URLs of ${other}" 3 "pubkey_url"
			# only the files are named for the other level; URLs match the declaration
			build_fake_repo "$fake_repo" "$declared" "$declared" "$other" "$declared" "$signing_context"
			run_check "$fake_repo"
			expect_check "L4 declared ${declared}, files of ${other}" 3 "missing"
		done
	done
}

# ---------------------------------------------------------------------------
# L6 a signature made under another context fails, at every level (P9)
# ---------------------------------------------------------------------------
test_l6_other_context() {
	local level
	for level in $test_levels; do
		build_fake_repo "$fake_repo" "$level" "$level" "$level" "$level" "other/context"
		run_check "$fake_repo"
		expect_check "L6 ${level} signature under another context" 3 "does not verify"
	done
}

# ---------------------------------------------------------------------------
# L5 OpenSSL itself vs the Wycheproof subset (P6)
# ---------------------------------------------------------------------------
# OpenSSL 3.x `pkeyutl -rawin` cannot read an empty message ("Could not allocate
# 0 bytes"); 4.x can. A test is set aside for this reason only when ALL of:
# message length 0, that exact message in the stderr, OpenSSL's major version 3.
# Anything else is compared with Wycheproof as usual. Per level, more than this
# many set aside is a FAIL (measured with OpenSSL 3.6.3: 2 per level).
WP_EMPTY_MESSAGE_SKIP_MAX_PER_LEVEL=2
WP_EMPTY_MESSAGE_ERROR_TEXT="Could not allocate 0 bytes"
wp_work="${WORK}/wp"; mkdir -p "$wp_work"
wp_err_path="${wp_work}/openssl-stderr.txt"   # the last wp_verify's stderr

# wp_verify <der-hex> <msg-hex> <sig-hex> [<ctx-hex>] -> 0 verified, else 1.
# The ctx argument (even an empty one) switches hexcontext-string on. The
# openssl stderr of the call is left in $wp_err_path.
wp_verify() {
	printf '%s' "$1" | xxd -r -p > "${wp_work}/key.der"
	printf '%s' "$2" | xxd -r -p > "${wp_work}/msg.bin"
	printf '%s' "$3" | xxd -r -p > "${wp_work}/sig.bin"
	if [ "$#" -ge 4 ]; then
		"$OSSL" pkeyutl -verify -pubin -keyform DER -inkey "${wp_work}/key.der" -rawin \
			-in "${wp_work}/msg.bin" -sigfile "${wp_work}/sig.bin" \
			-pkeyopt "hexcontext-string:$4" </dev/null >/dev/null 2>"$wp_err_path"
	else
		"$OSSL" pkeyutl -verify -pubin -keyform DER -inkey "${wp_work}/key.der" -rawin \
			-in "${wp_work}/msg.bin" -sigfile "${wp_work}/sig.bin" </dev/null >/dev/null 2>"$wp_err_path"
	fi
}

# wp_openssl_major -> prints the major version of "OpenSSL <n>.<n>.<n> ..." and
# returns 0; anything else (LibreSSL, an unreadable line) prints nothing, returns 1.
wp_openssl_major() {
	local product version _rest
	read -r product version _rest < <("$OSSL" version 2>/dev/null) || return 1
	[ "$product" = "OpenSSL" ] || return 1
	case "$version" in
		[0-9]*.[0-9]*.[0-9]*) printf '%s\n' "${version%%.*}" ;;
		*) return 1 ;;
	esac
}

# Every field is prefixed so an empty value cannot collapse the tab-split.
wp_level_rows() { # <level> -> tcId, result, c:<ctx>|none, k:<der>, m:<msg>, s:<sig>
	jq -r --arg l "$1" '.levels[$l][] | [.tcId, .result,
		(if has("ctx") then "c:" + .ctx else "none" end),
		"k:" + .publicKeyDer, "m:" + .msg, "s:" + .sig] | @tsv' "$subset_path"
}

test_l5_wycheproof() {
	local level rows_path tc_id result ctx_field der_field msg_field sig_field der msg sig
	local baseline_row baseline_der baseline_msg baseline_sig
	local valid_passed checked_count skipped_count level_skipped ctx_supported der_supported verdict_ok
	local total_skipped=0 total_checked=0 openssl_major empty_skipped_count
	openssl_major="$(wp_openssl_major)" || openssl_major=""
	[ -f "$subset_path" ] || { t_fail "L5 test data present"; return 0; }
	for level in $test_levels; do
		rows_path="${wp_work}/rows.tsv"
		wp_level_rows "$level" > "$rows_path"
		if [ ! -s "$rows_path" ]; then t_fail "L5 ${level}: the test data has no tests for this level"; continue; fi
		# probe: the first ctx-less valid test with a non-empty message decides
		# whether DER keys and hexcontext-string are usable by this OpenSSL.
		der_supported=0; ctx_supported=0
		baseline_row="$(awk -F '\t' '$2=="valid" && $3=="none" && $5!="m:" {print; exit}' "$rows_path")"
		if [ -n "$baseline_row" ]; then
			baseline_der="$(printf '%s' "$baseline_row" | cut -f4)"; baseline_der="${baseline_der#k:}"
			baseline_msg="$(printf '%s' "$baseline_row" | cut -f5)"; baseline_msg="${baseline_msg#m:}"
			baseline_sig="$(printf '%s' "$baseline_row" | cut -f6)"; baseline_sig="${baseline_sig#s:}"
			wp_verify "$baseline_der" "$baseline_msg" "$baseline_sig" && der_supported=1
			if [ "$der_supported" = 1 ] && wp_verify "$baseline_der" "$baseline_msg" "$baseline_sig" ""; then ctx_supported=1; fi
		fi
		valid_passed=0; checked_count=0; skipped_count=0; empty_skipped_count=0
		while IFS=$'\t' read -r tc_id result ctx_field der_field msg_field sig_field; do
			der="${der_field#k:}"; msg="${msg_field#m:}"; sig="${sig_field#s:}"
			level_skipped=""
			if [ "$der_supported" = 0 ]; then level_skipped="DER public key not usable (-keyform DER)"
			elif [ "$ctx_field" != "none" ] && [ "$ctx_supported" = 0 ]; then level_skipped="hexcontext-string not usable"; fi
			if [ -n "$level_skipped" ]; then
				echo "SKIPPED-WP: ${level} tcId=${tc_id} reason=${level_skipped}"
				skipped_count=$((skipped_count + 1)); continue
			fi
			rm -f "$wp_err_path"
			if [ "$ctx_field" = "none" ]; then wp_verify "$der" "$msg" "$sig"; else wp_verify "$der" "$msg" "$sig" "${ctx_field#c:}"; fi
			verdict_ok=$?   # 0 = OpenSSL verified
			# Set aside only when every condition holds (see the constants above);
			# a missing one falls through to the Wycheproof comparison.
			if [ "$verdict_ok" != 0 ] && [ -z "$msg" ] && [ "$openssl_major" = "3" ] \
				&& grep -q "$WP_EMPTY_MESSAGE_ERROR_TEXT" "$wp_err_path" 2>/dev/null; then
				echo "SKIPPED-WP: ${level} tcId=${tc_id} reason=pkeyutl cannot read an empty message (no verdict)"
				skipped_count=$((skipped_count + 1)); empty_skipped_count=$((empty_skipped_count + 1)); continue
			fi
			checked_count=$((checked_count + 1))
			case "$result" in
				valid)
					if [ "$verdict_ok" = 0 ]; then valid_passed=$((valid_passed + 1))
					else t_fail "L5 ${level} tcId=${tc_id}: Wycheproof says valid, OpenSSL rejects"; fi ;;
				invalid)
					[ "$verdict_ok" != 0 ] || t_fail "L5 ${level} tcId=${tc_id}: Wycheproof says invalid, OpenSSL accepts" ;;
				*) t_fail "L5 ${level} tcId=${tc_id}: unknown result '${result}' (only valid / invalid are understood)" ;;
			esac
		done < "$rows_path"
		echo "L5 ${level}: ${empty_skipped_count} empty-message tests set aside (max ${WP_EMPTY_MESSAGE_SKIP_MAX_PER_LEVEL})"
		if [ "$empty_skipped_count" -gt "$WP_EMPTY_MESSAGE_SKIP_MAX_PER_LEVEL" ]; then
			t_fail "L5 ${level}: ${empty_skipped_count} empty-message tests set aside, more than ${WP_EMPTY_MESSAGE_SKIP_MAX_PER_LEVEL}"
		fi
		# positive control: OpenSSL must have verified at least one valid test, or
		# every "invalid -> rejected" above could be a dead OpenSSL.
		if [ "$valid_passed" -ge 1 ]; then
			t_pass "L5 ${level}: ${valid_passed} valid verified, ${checked_count} checked, ${skipped_count} skipped"
		else
			t_fail "L5 ${level}: no valid test verified (positive control missing)"
		fi
		total_skipped=$((total_skipped + skipped_count)); total_checked=$((total_checked + checked_count))
	done
	echo "L5 SKIPPED-WP total: ${total_skipped} (checked ${total_checked}) with $("$OSSL" version | cut -d' ' -f1-2)"
}

# L5b the test data and the extractor name the same commit and file hashes.
test_l5b_data_matches_extractor() {
	local want_commit got_commit level_number level_name want_sha got_sha subset_bytes
	want_commit="$(sed -n 's/^WYCHEPROOF_COMMIT="\(.*\)"$/\1/p' "$extract_script_path")"
	got_commit="$(jq -r '.source.commit' "$subset_path")"
	if [ -n "$want_commit" ] && [ "$want_commit" = "$got_commit" ]; then t_pass "L5b data commit equals the extractor's WYCHEPROOF_COMMIT"
	else t_fail "L5b data commit '${got_commit}' vs extractor '${want_commit}'"; fi
	for level_number in $test_level_numbers; do
		level_name="ML-DSA-${level_number}"
		want_sha="$(sed -n "s/^WYCHEPROOF_SHA256_${level_number}=\"\(.*\)\"\$/\1/p" "$extract_script_path")"
		got_sha="$(jq -r --arg l "$level_name" '.source.files[$l].sha256' "$subset_path")"
		if [ -n "$want_sha" ] && [ "$want_sha" = "$got_sha" ]; then t_pass "L5b ${level_name} file sha256 equals the extractor's constant"
		else t_fail "L5b ${level_name} sha256 '${got_sha}' vs extractor '${want_sha}'"; fi
	done
	subset_bytes="$(wc -c < "$subset_path" | tr -d ' ')"
	[ "$subset_bytes" -le 1048576 ] && t_pass "L5b test data is ${subset_bytes} bytes (<= 1 MiB)" || t_fail "L5b test data is ${subset_bytes} bytes (> 1 MiB)"
	# a test without ctx must not carry a ctx item (not even an empty one)
	if jq -e '[.levels[][] | select(has("ctx") and (.ctx | type != "string"))] | length == 0' "$subset_path" >/dev/null; then
		t_pass "L5b every ctx item is a string"; else t_fail "L5b a ctx item is not a string"; fi
}

# ---------------------------------------------------------------------------
# T0 the extractor script (no network: fake originals built from the test data)
# ---------------------------------------------------------------------------
# fake_original_path <dir> <number> — where the extractor looks for one original.
fake_original_path() { printf '%s/mldsa_%s_verify_test.json\n' "$1" "$2"; }

# make_fake_originals <dir> — writes the three originals' shape from the data.
make_fake_originals() {
	local dir="$1" level_number
	mkdir -p "$dir"
	for level_number in $test_level_numbers; do
		jq -c --arg l "ML-DSA-${level_number}" '{testGroups: (.levels[$l] | group_by(.publicKeyDer)
			| map({publicKeyDer: .[0].publicKeyDer, tests: map(del(.publicKeyDer))}))}' "$subset_path" \
			> "$(fake_original_path "$dir" "$level_number")"
	done
}

# expect_extract_refused <name> <script> <originals_dir> <expected stderr needle>
expect_extract_refused() {
	local out_path="${WORK}/t0-out.json" err
	rm -f "$out_path"
	err="$(bash "$2" "$3" "$out_path" 2>&1 >/dev/null)"; local rc=$?
	if [ "$rc" != 1 ]; then t_fail "$1" "want exit 1 got $rc"; return 0; fi
	if [ -e "$out_path" ]; then t_fail "$1" "the output file was created"; return 0; fi
	case "$err" in *"$4"*) t_pass "$1 (exit 1, nothing written)" ;; *) t_fail "$1" "stderr lacks '$4': $err" ;; esac
}

test_t0_extractor() {
	local fake_dir="${WORK}/t0-originals" level_number sha out_path="${WORK}/t0-out.json"
	# the script finds scripts/lib relative to itself: give the modified copies the same layout
	local modified_dir="${WORK}/t0-layout/tests/identity-pq-levels"
	local modified_script="${modified_dir}/extract-wycheproof-subset.sh"
	mkdir -p "$modified_dir" "${WORK}/t0-layout/scripts"
	cp -R "${REPO_SRC}/scripts/lib" "${WORK}/t0-layout/scripts/lib"
	# no originals at all
	expect_extract_refused "T0 original files missing" "$extract_script_path" "${WORK}/t0-nowhere" "original file missing"
	# originals whose SHA-256 differs from the constants
	make_fake_originals "$fake_dir"
	expect_extract_refused "T0 original with a different SHA-256" "$extract_script_path" "$fake_dir" "sha256 mismatch"
	# one byte changed in one of the originals: still refused (the other two would pass)
	printf ' ' >> "$(fake_original_path "$fake_dir" 65)"
	expect_extract_refused "T0 original with one byte appended" "$extract_script_path" "$fake_dir" "sha256 mismatch"
	# the writing path: a copy of the script whose SHA constants are those of the
	# fake originals (so the check passes) must write; with a tiny size limit it must refuse
	make_fake_originals "$fake_dir"
	local sed_args=()
	for level_number in $test_level_numbers; do
		sha="$(fyipq__sha256_hex < "$(fake_original_path "$fake_dir" "$level_number")")"
		sed_args+=(-e "s/^WYCHEPROOF_SHA256_${level_number}=.*/WYCHEPROOF_SHA256_${level_number}=\"${sha}\"/")
	done
	sed "${sed_args[@]}" "$extract_script_path" > "$modified_script"
	rm -f "$out_path"
	if bash "$modified_script" "$fake_dir" "$out_path" >/dev/null 2>&1 \
		&& [ "$(jq -c '[.levels[][].tcId]' "$out_path")" = "$(jq -c '[.levels[][].tcId]' "$subset_path")" ]; then
		t_pass "T0 matching originals are written (same tests as the data)"
	else
		t_fail "T0 matching originals are not written"
	fi
	sed -e 's/^SUBSET_MAX_BYTES=.*/SUBSET_MAX_BYTES=100/' "$modified_script" > "${modified_dir}/extract-small.sh"
	expect_extract_refused "T0 subset over the size limit" "${modified_dir}/extract-small.sh" "$fake_dir" "limit 100"
}

# ---------------------------------------------------------------------------
# L7 schema enum == accepted set; the example passes at 44/65/87, not at 128 (P7)
# ---------------------------------------------------------------------------
AJV_INVOKE=()
if command -v ajv >/dev/null 2>&1; then
	AJV_INVOKE=(ajv)
elif command -v npx >/dev/null 2>&1; then
	AJV_INVOKE=(npx --yes -p ajv-cli@5.0.0 -p ajv-formats@3.0.1 ajv)
fi
ajv_validate() { # <schema> <data> -> 0 valid
	"${AJV_INVOKE[@]}" validate --strict=false -s "$1" -d "$2" --spec=draft2020 -c ajv-formats >/dev/null 2>&1
}

test_l7_schema_enum() {
	local schema_enum accepted level example_copy="${WORK}/example-level.json"
	schema_enum="$(jq -r '.properties.verification_pq.properties.algorithm.enum | sort | join(" ")' "$schema_path")"
	accepted="$(printf '%s\n' $FYIPQ_ACCEPTED_ALGORITHMS | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
	if [ -n "$schema_enum" ] && [ "$schema_enum" = "$accepted" ]; then t_pass "L7 schema enum equals FYIPQ_ACCEPTED_ALGORITHMS (${accepted})"
	else t_fail "L7 schema enum '${schema_enum}' vs accepted '${accepted}'"; fi
	if [ "${#AJV_INVOKE[@]}" -eq 0 ]; then
		if [ "${FY_REQUIRE_PQ:-0}" = "1" ]; then t_fail "L7 ajv unavailable (FY_REQUIRE_PQ=1)"; else echo "SKIP: L7 ajv part (no ajv, no npx)"; fi
		return 0
	fi
	local positives_ok=1
	for level in $test_levels; do
		jq --arg a "$level" '.verification_pq.algorithm = $a' "$example_path" > "$example_copy"
		if ajv_validate "$schema_path" "$example_copy"; then t_pass "L7 example with ${level} passes the schema"
		else t_fail "L7 example with ${level} fails the schema"; positives_ok=0; fi
	done
	# the negative only counts when ajv demonstrably works (all positives passed):
	# a crashing validator would otherwise make "fails the schema" a free pass
	if [ "$positives_ok" = 0 ]; then t_fail "L7 ML-DSA-128 case not evaluated (the validator did not pass the positives)"; return 0; fi
	jq '.verification_pq.algorithm = "ML-DSA-128"' "$example_path" > "$example_copy"
	if ajv_validate "$schema_path" "$example_copy"; then t_fail "L7 example with ML-DSA-128 passes the schema (must fail)"
	else t_pass "L7 example with ML-DSA-128 fails the schema"; fi
}

# ---------------------------------------------------------------------------
test_l0_library_set
test_l1_every_level_passes
test_l2_declaration_vs_key
test_l4_declaration_vs_names
test_l6_other_context
test_l5_wycheproof
test_l5b_data_matches_extractor
test_t0_extractor
test_l7_schema_enum

t_summary identity-pq-levels && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL"; exit 1; }
