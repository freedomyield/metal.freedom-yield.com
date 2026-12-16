#!/usr/bin/env bash
# scripts/check-commit.sh — check one commit in a throwaway Linux container and keep a
# record of the result; later, judge that record.
#
#   bash scripts/check-commit.sh run <commit> [--only=<name>]
#   bash scripts/check-commit.sh verify <commit>
#
# run     Bundles the commit's whole history (git bundle), runs every check of the
#         commit's scripts/commit-check/checks.list in a container (the bundle is the
#         only mount: read-only; no docker.sock), copies results.tsv out, writes
#         record.json, then judges it with `verify`. The record is deleted before
#         the run starts, so an interrupted run never leaves an old pass behind.
#         A commit that already has a passing record is not run again.
#         --only=<name> runs one check, prints the result, and writes and deletes
#         NO record (it is not a pass record).
#         Exit: 0 the record passes / 1 it does not / 2 refused or misused (nothing run)
# verify  Judges the record of <commit> on every call; the record carries no verdict.
#         Passes only when ALL hold: the file exists and is JSON; .commit is this
#         commit; .complete is true; .container_exit_code is the number 0; .checks
#         has exactly the names of the commit's checks.list, in order (none missing,
#         extra or repeated; the list is not empty); every .exit_code is the number 0.
#         Exit: 0 pass / 1 not pass / 2 usage error
#
# The scripts that run (this file and scripts/commit-check/) must equal the commit's own
# copies and have no untracked file, otherwise nothing is run.
# The image is built from `git archive <commit>` of scripts/commit-check and
# scripts/setup-schema-validator.sh, never from the working tree.
#
# Records: <main checkout>/.local/commit-checks/<commit>/{record.json,run.log}
# (git's common dir's parent, so a removed worktree keeps them).
#
# CHAIN: none. PRIME_DIRECTIVE: safe — no broadcast; docker runs only a container of
#        our own name (metal-commit-check-<12 chars of the commit>).
set -u
set -o pipefail

IMAGE_NAME="metal-commit-check"
CONTAINER_PREFIX="metal-commit-check-"
RECORD_SUBDIR=".local/commit-checks"
RECORD_FILE="record.json"
RUN_LOG_FILE="run.log"
CHECKS_LIST_RELPATH="scripts/commit-check/checks.list"
GUARDED_RELPATHS="scripts/check-commit.sh scripts/commit-check"
BUILD_MATERIAL_RELPATHS="scripts/commit-check scripts/setup-schema-validator.sh"
CONTAINER_BUNDLE_PATH="/bundle/repo.bundle"
CONTAINER_RESULTS_PATH="/home/runner/results.tsv"
SCHEMA_VERSION=1

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)" || exit 2

usage_exit() {
	echo "usage: bash scripts/check-commit.sh run <commit> [--only=<name>] | verify <commit>" >&2
	exit 2
}

resolve_commit() { # <rev> -> full sha, or empty
	git -C "$REPO_ROOT" rev-parse --verify --quiet "$1^{commit}" 2>/dev/null
}

record_dir_for() { # <full sha>
	local common
	common="$(cd "$REPO_ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)" || return 1
	printf '%s/%s/%s\n' "$(dirname "$common")" "$RECORD_SUBDIR" "$1"
}

# ---------------------------------------------------------------- verify

# expected_names <commit> -> the check names of the commit's checks.list, one per line.
expected_names() {
	git -C "$REPO_ROOT" show "$1:$CHECKS_LIST_RELPATH" 2>/dev/null | awk -F'\t' '$0 !~ /^#/ && $1 != "" { print $1 }'
}

verify_record() { # <full sha> -> 0 pass / 1 not pass. Prints one reason line when not.
	local sha="$1" dir record names names_json
	if ! command -v jq >/dev/null 2>&1; then
		echo "NOT PASS: jq is not available, cannot judge"
		return 1
	fi
	dir="$(record_dir_for "$sha")" || {
		echo "NOT PASS: cannot locate the record dir"
		return 1
	}
	record="$dir/$RECORD_FILE"
	if [ ! -f "$record" ]; then
		echo "NOT PASS: no record at $RECORD_SUBDIR/$sha/$RECORD_FILE"
		return 1
	fi
	if ! jq -e . "$record" >/dev/null 2>&1; then
		echo "NOT PASS: the record is not JSON"
		return 1
	fi
	names="$(expected_names "$sha")"
	if [ -z "$names" ]; then
		echo "NOT PASS: the commit has no checks.list or it lists no check"
		return 1
	fi
	names_json="$(printf '%s\n' "$names" | jq -R . | jq -s .)" || return 1
	if jq -e --arg c "$sha" --argjson names "$names_json" '
		(type == "object")
		and (.commit == $c)
		and (.complete == true)
		and ((.container_exit_code | type) == "number") and (.container_exit_code == 0)
		and ((.checks | type) == "array")
		and (all(.checks[]; type == "object"))
		and ([.checks[].name] == $names)
		and (all(.checks[]; ((.exit_code | type) == "number") and (.exit_code == 0)))
	' "$record" >/dev/null 2>&1; then
		echo "PASS: $sha"
		return 0
	fi
	echo "NOT PASS: the record does not satisfy every condition (commit, complete, container exit, check names, check exit codes)"
	return 1
}

cmd_verify() {
	[ "$#" -eq 1 ] || usage_exit
	local sha
	sha="$(resolve_commit "$1")"
	if [ -z "$sha" ]; then
		echo "unknown commit: $1" >&2
		exit 2
	fi
	verify_record "$sha"
	exit $?
}

# ---------------------------------------------------------------- run

TMP_DIR=""
CREATED_CONTAINER=""
BUNDLE_REF=""

remove_run_leftovers() {
	if [ -n "$CREATED_CONTAINER" ]; then
		docker rm -f "$CREATED_CONTAINER" >/dev/null 2>&1
		CREATED_CONTAINER=""
	fi
	if [ -n "$BUNDLE_REF" ]; then
		git -C "$REPO_ROOT" update-ref -d "$BUNDLE_REF" >/dev/null 2>&1
		BUNDLE_REF=""
	fi
	if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
		rm -rf "$TMP_DIR"
	fi
}

refuse_run() { # <message>
	echo "refused: $1" >&2
	exit 2
}

# The scripts that run must be the commit's own: no difference, nothing untracked.
assert_runner_matches_commit() { # <full sha>
	local sha="$1" others
	# shellcheck disable=SC2086 # GUARDED_RELPATHS is a fixed list of paths without spaces
	if ! git -C "$REPO_ROOT" diff --quiet "$sha" -- $GUARDED_RELPATHS; then
		refuse_run "scripts/check-commit.sh or scripts/commit-check/ differs from commit $sha (commit your change first)"
	fi
	# shellcheck disable=SC2086
	others="$(git -C "$REPO_ROOT" ls-files --others --exclude-standard -- $GUARDED_RELPATHS)"
	if [ -n "$others" ]; then
		refuse_run "untracked files under scripts/check-commit.sh or scripts/commit-check/: $(printf '%s' "$others" | tr '\n' ' ')"
	fi
	if ! git -C "$REPO_ROOT" cat-file -e "$sha:$CHECKS_LIST_RELPATH" 2>/dev/null; then
		refuse_run "commit $sha has no $CHECKS_LIST_RELPATH"
	fi
}

build_image() { # <full sha>
	local sha="$1" ctx
	ctx="$TMP_DIR/build-context"
	mkdir -p "$ctx" || return 1
	# shellcheck disable=SC2086 # BUILD_MATERIAL_RELPATHS is a fixed list of paths without spaces
	git -C "$REPO_ROOT" archive "$sha" $BUILD_MATERIAL_RELPATHS | tar -x -C "$ctx" || return 1
	docker build --quiet -f "$ctx/scripts/commit-check/Dockerfile" -t "$IMAGE_NAME" "$ctx" >/dev/null
}

make_bundle() { # <full sha> <output file>
	BUNDLE_REF="refs/commit-check/$1"
	git -C "$REPO_ROOT" update-ref "$BUNDLE_REF" "$1" || return 1
	git -C "$REPO_ROOT" bundle create "$2" "$BUNDLE_REF" >/dev/null 2>&1
	local rc=$?
	git -C "$REPO_ROOT" update-ref -d "$BUNDLE_REF" >/dev/null 2>&1
	BUNDLE_REF=""
	chmod 0644 "$2" 2>/dev/null
	return "$rc"
}

# checks_json_from_results <results.tsv> -> JSON array of {name, exit_code, seconds}
checks_json_from_results() {
	awk -F'\t' 'NF == 3 { print }' "$1" | jq -R -s '
		split("\n") | map(select(length > 0) | split("\t") | {
			name: .[0],
			exit_code: (.[1] | if test("^[0-9]+$") then tonumber else null end),
			seconds: (.[2] | if test("^[0-9]+$") then tonumber else null end)
		})'
}

results_complete() { # <results.tsv>
	[ -s "$1" ] && [ "$(tail -n 1 "$1")" = "COMPLETE" ]
}

cmd_run() {
	[ "$#" -ge 1 ] || usage_exit
	local rev="$1" only="" sha dir name started finished bundle results run_status record_tmp
	shift
	for arg in "$@"; do
		case "$arg" in
		--only=?*) only="${arg#--only=}" ;;
		*) usage_exit ;;
		esac
	done
	command -v jq >/dev/null 2>&1 || refuse_run "jq is not available"
	command -v docker >/dev/null 2>&1 || refuse_run "docker is not available"

	sha="$(resolve_commit "$rev")"
	[ -n "$sha" ] || refuse_run "unknown commit: $rev"
	dir="$(record_dir_for "$sha")" || refuse_run "cannot locate the record dir"
	name="${CONTAINER_PREFIX}$(printf '%s' "$sha" | cut -c1-12)"

	assert_runner_matches_commit "$sha"

	if [ -z "$only" ] && [ -f "$dir/$RECORD_FILE" ] && verify_record "$sha" >/dev/null; then
		echo "already passes (record kept, not run again): $sha"
		exit 0
	fi
	if docker container inspect "$name" >/dev/null 2>&1; then
		refuse_run "a container named $name already exists (not removed; remove it yourself if it is stale)"
	fi

	TMP_DIR="$(mktemp -d "${TMPDIR:-/var/tmp}/check-commit.XXXXXX")" || refuse_run "cannot make a temp dir"
	trap remove_run_leftovers EXIT
	trap 'exit 130' INT TERM
	bundle="$TMP_DIR/repo.bundle"
	results="$TMP_DIR/results.tsv"

	if [ -z "$only" ]; then
		rm -f "$dir/$RECORD_FILE" "$dir/$RUN_LOG_FILE"
		mkdir -p "$dir" || refuse_run "cannot make $dir"
	fi

	echo "== build image ($IMAGE_NAME)"
	build_image "$sha" || { echo "image build failed" >&2; exit 1; }
	echo "== bundle $sha"
	make_bundle "$sha" "$bundle" || { echo "git bundle failed" >&2; exit 1; }

	started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	if [ -n "$only" ]; then
		docker create --name "$name" --init \
			--mount "type=bind,source=$bundle,target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" "--only=$only" >/dev/null || { echo "docker create failed" >&2; exit 1; }
	else
		docker create --name "$name" --init \
			--mount "type=bind,source=$bundle,target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" >/dev/null || { echo "docker create failed" >&2; exit 1; }
	fi
	CREATED_CONTAINER="$name"

	echo "== run in container $name"
	if [ -n "$only" ]; then
		docker start -a "$name" 2>&1
		run_status=$?
	else
		docker start -a "$name" 2>&1 | tee "$dir/$RUN_LOG_FILE"
		run_status="${PIPESTATUS[0]}"
	fi
	finished="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

	docker cp "$name:$CONTAINER_RESULTS_PATH" "$results" >/dev/null 2>&1 || : >"$results"
	docker rm "$name" >/dev/null 2>&1 && CREATED_CONTAINER=""

	if [ -n "$only" ]; then
		echo "== --only=$only: this is NOT a pass record (nothing written, nothing deleted)"
		cat "$results"
		if results_complete "$results" && [ "$run_status" -eq 0 ] \
			&& [ "$(checks_json_from_results "$results" | jq 'all(.[]; .exit_code == 0) and length > 0')" = "true" ]; then
			exit 0
		fi
		exit 1
	fi

	record_tmp="$dir/.$RECORD_FILE.$$"
	local complete=false
	results_complete "$results" && complete=true
	jq -n \
		--argjson schema_version "$SCHEMA_VERSION" \
		--arg commit "$sha" \
		--arg tree "$(git -C "$REPO_ROOT" rev-parse "$sha^{tree}")" \
		--arg image_id "$(docker image inspect --format '{{.Id}}' "$IMAGE_NAME" 2>/dev/null)" \
		--arg started "$started" --arg finished "$finished" \
		--argjson container_exit_code "$run_status" \
		--argjson complete "$complete" \
		--argjson checks "$(checks_json_from_results "$results")" \
		'{schema_version: $schema_version, commit: $commit, tree: $tree, image_id: $image_id,
		  started_at_utc: $started, finished_at_utc: $finished,
		  container_exit_code: $container_exit_code, complete: $complete, checks: $checks}' >"$record_tmp" \
		&& mv "$record_tmp" "$dir/$RECORD_FILE" || {
		rm -f "$record_tmp"
		echo "could not write the record" >&2
		exit 1
	}

	verify_record "$sha"
	exit $?
}

[ "$#" -ge 1 ] || usage_exit
sub="$1"
shift
case "$sub" in
run) cmd_run "$@" ;;
verify) cmd_verify "$@" ;;
*) usage_exit ;;
esac
