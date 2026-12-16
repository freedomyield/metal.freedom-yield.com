#!/usr/bin/env bash
# scripts/commit-check/run-checks.sh <commit> [--only=<name>] — runs INSIDE the
# throwaway container (see Dockerfile). Clones the read-only bundle, installs the
# node modules, then runs every command of checks.list once, in order. A failing
# check does not stop the rest. Writes results.tsv (name, exit code, seconds) and,
# only after every check has run, a last line `COMPLETE`.
#
# Exit codes: 0 reached the end (individual results are in results.tsv)
#             1 stopped early (bad bundle, HEAD differs, npm ci failed)
#             2 usage error
#
# CHAIN: none. PRIME_DIRECTIVE: safe — no network call except `npm ci`.
set -u

BUNDLE_PATH="${COMMIT_CHECK_BUNDLE:-/bundle/repo.bundle}"
WORK_DIR="${COMMIT_CHECK_WORK:-$HOME/work}"
RESULTS_FILE="${COMMIT_CHECK_RESULTS:-$HOME/results.tsv}"
CHECKS_LIST_RELPATH="scripts/commit-check/checks.list"

commit=""
only=""
for arg in "$@"; do
	case "$arg" in
	--only=*) only="${arg#--only=}" ;;
	-*)
		echo "usage: run-checks.sh <commit> [--only=<name>]" >&2
		exit 2
		;;
	*)
		if [ -n "$commit" ]; then
			echo "usage: run-checks.sh <commit> [--only=<name>]" >&2
			exit 2
		fi
		commit="$arg"
		;;
	esac
done
if [ -z "$commit" ]; then
	echo "usage: run-checks.sh <commit> [--only=<name>]" >&2
	exit 2
fi

: >"$RESULTS_FILE"

if [ ! -r "$BUNDLE_PATH" ]; then
	echo "bundle not readable: $BUNDLE_PATH" >&2
	exit 1
fi
rm -rf "$WORK_DIR"
git init --quiet "$WORK_DIR" || exit 1
# The bundle carries one ref of the runner's own making; take every ref it has.
git -C "$WORK_DIR" fetch --quiet "$BUNDLE_PATH" '+refs/*:refs/bundle/*' || exit 1
git -C "$WORK_DIR" checkout --quiet --detach "$commit" || exit 1
head_sha="$(git -C "$WORK_DIR" rev-parse HEAD)"
if [ "$head_sha" != "$commit" ]; then
	echo "HEAD $head_sha is not the requested commit $commit" >&2
	exit 1
fi

cd "$WORK_DIR" || exit 1
if [ ! -r "$CHECKS_LIST_RELPATH" ]; then
	echo "no $CHECKS_LIST_RELPATH in the commit" >&2
	exit 1
fi

echo "== npm ci"
if ! npm ci --no-audit --no-fund </dev/null; then
	echo "npm ci failed: no check is run" >&2
	exit 1
fi

ran=0
while IFS=$'\t' read -r name cmd <&3; do
	case "$name" in '' | '#'*) continue ;; esac
	if [ -n "$only" ] && [ "$name" != "$only" ]; then
		continue
	fi
	ran=$((ran + 1))
	echo "== $name: $cmd"
	started=$SECONDS
	bash -c "$cmd" </dev/null
	rc=$?
	printf '%s\t%s\t%s\n' "$name" "$rc" "$((SECONDS - started))" >>"$RESULTS_FILE"
	echo "== $name: exit $rc"
done 3<"$CHECKS_LIST_RELPATH"

if [ -n "$only" ] && [ "$ran" -eq 0 ]; then
	echo "no check named '$only' in $CHECKS_LIST_RELPATH" >&2
	exit 2
fi
echo COMPLETE >>"$RESULTS_FILE"
exit 0
