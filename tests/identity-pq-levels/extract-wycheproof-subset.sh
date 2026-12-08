#!/usr/bin/env bash
# extract-wycheproof-subset.sh — one-shot extractor: Wycheproof ML-DSA verify
# vectors -> the small test-data file read by test-identity-pq-levels.sh.
# Run by hand when the pinned commit changes; CI never runs it (CI reads only
# the committed subset, so the suite never touches the network).
#
# Usage: bash extract-wycheproof-subset.sh <dir-with-original-files> <output-file>
#   <dir>  holds the three original files fetched at WYCHEPROOF_COMMIT:
#          https://raw.githubusercontent.com/C2SP/wycheproof/<commit>/testvectors_v1/mldsa_{44,65,87}_verify_test.json
#   exit 0  <output-file> written (valid JSON, at most SUBSET_MAX_BYTES)
#   exit 1  an original file is missing / its SHA-256 differs from the constant
#           below / the subset would exceed SUBSET_MAX_BYTES. NOTHING is written
#           (the output file is not created or touched).
#   exit 2  bad usage / jq missing
#
# Data: C2SP/wycheproof, Apache-2.0. The originals are NOT kept in this repo.
# Selection: per level, one test for each (result, flags) pair (the smallest by
# msg+sig+key length, ties by lowest tcId), plus every test that carries a `ctx`
# (context string).
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — no broadcast pathway.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../../scripts/lib/identity-pq.sh
. "${SCRIPT_DIR}/../../scripts/lib/identity-pq.sh"

# ---- definitions (the one place for the data's origin) --------------------
WYCHEPROOF_REPO="C2SP/wycheproof"
WYCHEPROOF_COMMIT="20b256949ea8f21a11375619b1825027ca0668bd"
WYCHEPROOF_SHA256_44="f70759c95146ff3057ae9708438f6e8d25ba822e3af11d2e87bb20d9a9c39d0e"
WYCHEPROOF_SHA256_65="1ca235f61928421a173a171780beb00264ae9155dc33c52a11e1766cc7979034"
WYCHEPROOF_SHA256_87="54adffe10f6dad7941ffd97f77ad4e5c85cb3a54d44cf5ce1c95cb1757b9ba14"
WYCHEPROOF_LEVEL_NUMBERS="44 65 87"
SUBSET_MAX_BYTES=1048576
# ---------------------------------------------------------------------------

[ "$#" -eq 2 ] || { echo "usage: $0 <dir-with-original-files> <output-file>" >&2; exit 2; }
originals_dir="$1"
output_path="$2"
command -v jq >/dev/null 2>&1 || { echo "ERROR: jq not found" >&2; exit 2; }

. "${SCRIPT_DIR}/../lib/tmpdir-guard.sh"
work_dir="$(tg_make_tmpdir wycheproof-subset)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 2; }
trap 'tg_remove_tmpdir "$work_dir"' EXIT

# expected_sha256_for <number> — the constant for one level.
expected_sha256_for() {
	case "$1" in
		44) printf '%s\n' "$WYCHEPROOF_SHA256_44" ;;
		65) printf '%s\n' "$WYCHEPROOF_SHA256_65" ;;
		87) printf '%s\n' "$WYCHEPROOF_SHA256_87" ;;
		*) return 1 ;;
	esac
}

original_path_for() { printf '%s/mldsa_%s_verify_test.json\n' "$originals_dir" "$1"; }
original_repo_path_for() { printf 'testvectors_v1/mldsa_%s_verify_test.json\n' "$1"; }

# Every original is checked BEFORE anything is read from it or written.
for level_number in $WYCHEPROOF_LEVEL_NUMBERS; do
	original_path="$(original_path_for "$level_number")"
	[ -f "$original_path" ] || { echo "FAIL: original file missing: $original_path" >&2; exit 1; }
	actual_sha256="$(fyipq__sha256_hex < "$original_path")"
	wanted_sha256="$(expected_sha256_for "$level_number")"
	if [ "$actual_sha256" != "$wanted_sha256" ]; then
		echo "FAIL: sha256 mismatch for $(basename "$original_path"): got ${actual_sha256}, want ${wanted_sha256}" >&2
		exit 1
	fi
done

# select_level_subset <original> — flat list of the chosen tests of one level.
select_level_subset() {
	jq -c '
		[ .testGroups[] | .publicKeyDer as $der | .tests[] | . + {publicKeyDer: $der} ] as $all
		| ( [ $all[] | select(has("ctx")) ]
		  + ( $all | group_by([.result, (.flags | sort)]) | map(min_by([((.msg|length)+(.sig|length)+(.publicKeyDer|length)), .tcId])) ) )
		| unique_by(.tcId)
		| map( {tcId, publicKeyDer, msg, sig}
		     + (if has("ctx") then {ctx} else {} end)
		     + {result, flags} )
	' "$1"
}

subset_tmp="${work_dir}/subset.json"
levels_path="${work_dir}/levels.json"
levels_next_path="${work_dir}/levels-next.json"
level_subset_path="${work_dir}/level-subset.json"
files_json='{}'
printf '{}\n' > "$levels_path"
# The selected tests of one level can exceed Linux's 128 KiB limit on a single
# argument, so they travel through files in work_dir, never through jq arguments.
for level_number in $WYCHEPROOF_LEVEL_NUMBERS; do
	level_name="ML-DSA-${level_number}"
	original_path="$(original_path_for "$level_number")"
	select_level_subset "$original_path" > "$level_subset_path" || { echo "FAIL: cannot read $original_path" >&2; exit 1; }
	[ -s "$level_subset_path" ] || { echo "FAIL: empty selection for ${level_name}" >&2; exit 1; }
	files_json="$(printf '%s' "$files_json" | jq -c --arg l "$level_name" --arg p "$(original_repo_path_for "$level_number")" --arg s "$(expected_sha256_for "$level_number")" '. + {($l): {path:$p, sha256:$s}}')"
	jq -c --arg l "$level_name" --slurpfile t "$level_subset_path" '. + {($l): $t[0]}' "$levels_path" > "$levels_next_path" \
		|| { echo "FAIL: cannot add ${level_name}" >&2; exit 1; }
	mv "$levels_next_path" "$levels_path"
done

jq -n --arg repo "$WYCHEPROOF_REPO" --arg commit "$WYCHEPROOF_COMMIT" \
	--argjson files "$files_json" --slurpfile levels "$levels_path" \
	--arg selection "per level: one test (smallest msg+sig+key, ties lowest tcId) for each (result, flags) pair, plus every test that carries a ctx. Originals: Apache-2.0, not kept in this repo." \
	'{source:{repo:$repo, commit:$commit, files:$files}, selection:$selection, levels:$levels[0]}' > "$subset_tmp" \
	|| { echo "FAIL: cannot build the subset" >&2; exit 1; }

subset_bytes="$(wc -c < "$subset_tmp" | tr -d ' ')"
if [ "$subset_bytes" -gt "$SUBSET_MAX_BYTES" ]; then
	echo "FAIL: subset is ${subset_bytes} bytes, limit ${SUBSET_MAX_BYTES}" >&2
	exit 1
fi

cp "$subset_tmp" "$output_path" || { echo "FAIL: cannot write $output_path" >&2; exit 1; }
echo "OK: wrote $output_path (${subset_bytes} bytes)"
