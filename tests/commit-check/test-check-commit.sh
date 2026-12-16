#!/usr/bin/env bash
# test-check-commit.sh — suite for scripts/check-commit.sh (run / verify) and
# scripts/commit-check/run-checks.sh.
#
# CHAIN: none. A fake `docker` is put first on PATH (no real container, no daemon);
#        every repo is a throwaway one under a temp dir. run-checks.sh is run for real
#        against a throwaway bundle with an empty node dependency set.
#
# MUTANTS: COMMIT_CHECK_SRC_ROOT=<dir> makes the suite copy check-commit.sh and
# scripts/commit-check/ from <dir> instead of this repo (tests/commit-check/mutants.sh
# keeps a broken copy there and expects this suite to go red).
#
# Usage:  bash tests/commit-check/test-check-commit.sh
# Exit:   0 all pass / 1 any fail

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="${COMMIT_CHECK_SRC_ROOT:-$REPO_ROOT}"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
. "${REPO_ROOT}/tests/lib/assert.sh"

for f in scripts/check-commit.sh scripts/commit-check/run-checks.sh scripts/commit-check/checks.list; do
	if [ ! -f "$SRC/$f" ]; then
		echo "FATAL: missing $SRC/$f" >&2
		exit 1
	fi
done
for tool in jq git npm; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "FATAL: $tool not on PATH (needed to run this suite)" >&2
		exit 1
	fi
done

T="$(tg_make_tmpdir check-commit-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

export GIT_AUTHOR_NAME=tester GIT_AUTHOR_EMAIL=tester@example.invalid
export GIT_COMMITTER_NAME=tester GIT_COMMITTER_EMAIL=tester@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# ---- the fake docker ----------------------------------------------------------
FAKEBIN="$T/bin"
FAKE_LOG="$T/docker.log"
FAKE_KEEP="$T/kept"
mkdir -p "$FAKEBIN" "$FAKE_KEEP"
cat >"$FAKEBIN/docker" <<'FAKE'
#!/usr/bin/env bash
# Fake docker. Logs one line per argument ("ARG <value>"), after a "CALL <subcommand>" line.
{
	echo "CALL $1"
	for a in "$@"; do echo "ARG $a"; done
} >>"$FAKE_LOG"
case "$1" in
build) [ -z "${FAKE_BUILD_FAIL:-}" ] ;;
image) echo "sha256:fakeimage" ;;
container)
	# container inspect <name>
	[ -n "${FAKE_EXISTING_CONTAINER:-}" ] && [ "$3" = "$FAKE_EXISTING_CONTAINER" ]
	;;
create)
	prev=""
	for a in "$@"; do
		if [ "$prev" = "--mount" ]; then
			src="${a#*source=}"
			src="${src%%,*}"
			cp "$src" "$FAKE_KEEP/bundle" 2>/dev/null
		fi
		prev="$a"
	done
	echo fakecontainerid
	;;
start)
	echo "fake container output"
	exit "${FAKE_START_EXIT:-0}"
	;;
cp)
	if [ -n "${FAKE_RESULTS:-}" ] && [ -f "$FAKE_RESULTS" ]; then
		cp "$FAKE_RESULTS" "$3"
	else
		exit 1
	fi
	;;
rm) : ;;
*) : ;;
esac
FAKE
chmod +x "$FAKEBIN/docker"
export FAKE_LOG FAKE_KEEP
export PATH="$FAKEBIN:$PATH"

# ---- a throwaway repo ---------------------------------------------------------
R="$T/repo"
make_repo() {
	rm -rf "$R"
	mkdir -p "$R"
	(
		cd "$R" || exit 1
		git init -q
		git symbolic-ref HEAD refs/heads/main
		mkdir -p scripts public
		cp "$SRC/scripts/check-commit.sh" scripts/check-commit.sh
		cp -R "$SRC/scripts/commit-check" scripts/commit-check
		[ -f "$REPO_ROOT/scripts/setup-schema-validator.sh" ] && cp "$REPO_ROOT/scripts/setup-schema-validator.sh" scripts/
		printf 'alpha\ttrue\nbeta\ttrue\ngamma\ttrue\n' >scripts/commit-check/checks.list
		echo hello >public/index.html
		git add -A
		git commit -qm seed
	)
	SHA="$(git -C "$R" rev-parse HEAD)"
	REC="$R/.local/commit-checks/$SHA"
}

cc() { bash "$R/scripts/check-commit.sh" "$@"; }
fresh_log() { : >"$FAKE_LOG"; rm -f "$FAKE_KEEP/bundle"; }
log_has() { grep -qxF -- "$1" "$FAKE_LOG"; }
results_good="$T/results-good.tsv"
printf 'alpha\t0\t1\nbeta\t0\t2\ngamma\t0\t3\nCOMPLETE\n' >"$results_good"

expect_rc() { # <name> <want> <got>
	if [ "$2" = "$3" ]; then t_pass "$1"; else t_fail "$1" "want rc=$2 got rc=$3"; fi
}

# ============================================================================
# A. the verify matrix: a good record passes; each broken input does not
# ============================================================================
make_repo
export FAKE_RESULTS="$results_good"
unset FAKE_START_EXIT FAKE_BUILD_FAIL FAKE_EXISTING_CONTAINER
fresh_log
cc run "$SHA" >"$T/out.txt" 2>&1
expect_rc "A0 run with good results exits 0" 0 $?
cc verify "$SHA" >/dev/null 2>&1
expect_rc "A0 verify of the fresh record exits 0" 0 $?
GOOD="$(cat "$REC/record.json")"

verify_mut() { # <name> <jq filter producing the broken record>  -> verify must exit 1
	printf '%s' "$GOOD" | jq "$2" >"$REC/record.json"
	cc verify "$SHA" >/dev/null 2>&1
	expect_rc "A $1 -> not pass" 1 $?
	printf '%s' "$GOOD" >"$REC/record.json"
}
verify_mut "commit is another commit" '.commit = "0000000000000000000000000000000000000000"'
verify_mut "commit missing" 'del(.commit)'
verify_mut "complete false" '.complete = false'
verify_mut "complete missing" 'del(.complete)'
verify_mut "complete is the string true" '.complete = "true"'
verify_mut "container_exit_code 1" '.container_exit_code = 1'
verify_mut "container_exit_code null" '.container_exit_code = null'
verify_mut "container_exit_code is the string 0" '.container_exit_code = "0"'
verify_mut "container_exit_code missing" 'del(.container_exit_code)'
verify_mut "a check is missing" '.checks |= .[1:]'
verify_mut "the last check is missing" '.checks |= .[:2]'
verify_mut "an extra check" '.checks += [{"name":"delta","exit_code":0,"seconds":1}]'
verify_mut "a check repeated" '.checks += [.checks[0]]'
verify_mut "a check repeated in place of another" '.checks[2] = .checks[0]'
verify_mut "checks in another order" '.checks |= reverse'
verify_mut "checks empty" '.checks = []'
verify_mut "checks is not an array" '.checks = "x"'
verify_mut "checks missing" 'del(.checks)'
verify_mut "a check exit_code 1" '.checks[1].exit_code = 1'
verify_mut "a check exit_code null" '.checks[1].exit_code = null'
verify_mut "a check exit_code is the string 0" '.checks[1].exit_code = "0"'
verify_mut "a check exit_code missing" 'del(.checks[1].exit_code)'
verify_mut "the record is an array" '[.]'
printf 'this is not json' >"$REC/record.json"
cc verify "$SHA" >/dev/null 2>&1
expect_rc "A record not JSON -> not pass" 1 $?
rm -f "$REC/record.json"
cc verify "$SHA" >/dev/null 2>&1
expect_rc "A no record -> not pass" 1 $?
printf '%s' "$GOOD" >"$REC/record.json"
cc verify "$SHA" >/dev/null 2>&1
expect_rc "A restored good record passes again" 0 $?
# a list with no check at all: the commit's own checks.list is what names the expected checks
(
	cd "$R" || exit 1
	: >scripts/commit-check/checks.list
	git commit -qam "empty list"
)
SHA_EMPTY="$(git -C "$R" rev-parse HEAD)"
mkdir -p "$R/.local/commit-checks/$SHA_EMPTY"
jq --arg c "$SHA_EMPTY" '.commit = $c | .checks = []' <<<"$GOOD" >"$R/.local/commit-checks/$SHA_EMPTY/record.json"
cc verify "$SHA_EMPTY" >/dev/null 2>&1
expect_rc "A empty checks.list in the commit -> not pass even with empty checks" 1 $?
cc verify "doesnotexist" >/dev/null 2>&1
expect_rc "A unknown commit -> usage error 2" 2 $?
cc verify >/dev/null 2>&1
expect_rc "A verify without a commit -> usage error 2" 2 $?
cc bogus >/dev/null 2>&1
expect_rc "A unknown subcommand -> usage error 2" 2 $?
# the names come from the commit's own list, not from the working tree's
make_repo
cc run "$SHA" >/dev/null 2>&1
printf 'alpha\ttrue\nbeta\ttrue\ngamma\ttrue\ndelta\ttrue\n' >"$R/scripts/commit-check/checks.list"
cc verify "$SHA" >/dev/null 2>&1
expect_rc "A a passing record still passes when the working tree's checks.list changed later" 0 $?
git -C "$R" checkout -q -- scripts/commit-check/checks.list
# the record that belongs to a different commit, copied in place, does not pass
make_repo
cc run "$SHA" >/dev/null 2>&1
(cd "$R" && echo two >public/two.html && git add -A && git commit -qm second)
SHA2="$(git -C "$R" rev-parse HEAD)"
mkdir -p "$R/.local/commit-checks/$SHA2"
cp "$R/.local/commit-checks/$SHA/record.json" "$R/.local/commit-checks/$SHA2/record.json"
cc verify "$SHA2" >/dev/null 2>&1
expect_rc "A another commit's record copied in -> not pass" 1 $?

# ============================================================================
# B. run: verdicts, interruptions, the record is deleted before a run
# ============================================================================
make_repo
printf 'alpha\t0\t1\nbeta\t1\t2\ngamma\t0\t3\nCOMPLETE\n' >"$T/r-fail.tsv"
FAKE_RESULTS="$T/r-fail.tsv" cc run "$SHA" >/dev/null 2>&1
expect_rc "B a failing check -> run exits 1" 1 $?
cc verify "$SHA" >/dev/null 2>&1
expect_rc "B ... and the record does not pass" 1 $?
jq -e '.checks[1].exit_code == 1 and .complete == true' "$REC/record.json" >/dev/null 2>&1
expect_rc "B ... the failing code is recorded and the later check still ran" 0 $?

make_repo
printf 'alpha\t0\t1\nbeta\t0\t2\n' >"$T/r-cut.tsv"
FAKE_RESULTS="$T/r-cut.tsv" cc run "$SHA" >/dev/null 2>&1
expect_rc "B no COMPLETE line (cut short) -> run exits 1" 1 $?
jq -e '.complete == false' "$REC/record.json" >/dev/null 2>&1
expect_rc "B ... complete is false in the record" 0 $?

make_repo
FAKE_RESULTS="$T/does-not-exist.tsv" cc run "$SHA" >/dev/null 2>&1
expect_rc "B no results.tsv at all -> run exits 1" 1 $?
cc verify "$SHA" >/dev/null 2>&1
expect_rc "B ... not a pass" 1 $?

make_repo
FAKE_START_EXIT=137 cc run "$SHA" >/dev/null 2>&1
expect_rc "B container exits 137 though results look complete -> run exits 1" 1 $?
jq -e '.container_exit_code == 137' "$REC/record.json" >/dev/null 2>&1
expect_rc "B ... the container code is recorded" 0 $?

make_repo
mkdir -p "$REC"
echo '{"marker":"old"}' >"$REC/record.json"
echo old >"$REC/run.log"
fresh_log
FAKE_BUILD_FAIL=1 cc run "$SHA" >/dev/null 2>&1
expect_rc "B a run that stops early (build fails) -> exits 1" 1 $?
if [ ! -e "$REC/record.json" ] && [ ! -e "$REC/run.log" ]; then
	t_pass "B ... the previous record is gone before the run (no stale pass survives)"
else
	t_fail "B ... the previous record is gone before the run" "still there"
fi

make_repo
cc run "$SHA" >/dev/null 2>&1
fresh_log
cc run "$SHA" >"$T/out2.txt" 2>&1
expect_rc "B a commit that already passes -> run exits 0" 0 $?
if ! log_has "CALL create" && ! log_has "CALL build" && grep -q "already passes" "$T/out2.txt"; then
	t_pass "B ... without running anything again"
else
	t_fail "B ... without running anything again" "docker was called or no message"
fi

make_repo
cc run "$SHA" >/dev/null 2>&1
if [ -f "$REC/run.log" ] && grep -q "fake container output" "$REC/run.log"; then
	t_pass "B the screen output is also kept in run.log"
else
	t_fail "B the screen output is also kept in run.log"
fi
jq -e '(.schema_version == 1) and (.commit != null) and (.tree != null) and (.image_id != null) and (.started_at_utc != null) and (.finished_at_utc != null) and (.container_exit_code == 0) and (.complete == true) and ([.checks[] | keys] | all(. == ["exit_code","name","seconds"])) and (has("pass") | not) and (has("verdict") | not)' "$REC/record.json" >/dev/null 2>&1
expect_rc "B the record has the specified fields and carries no verdict" 0 $?
if [ -z "$(find "$REC" -name '.record.json.*' 2>/dev/null)" ]; then t_pass "B no temp record is left behind"; else t_fail "B no temp record is left behind"; fi

# ============================================================================
# C. what goes in: only the commit; the runner must equal the commit
# ============================================================================
make_repo
echo "uncommitted" >"$R/public/dirty.txt"
echo "changed" >>"$R/public/index.html"
fresh_log
cc run "$SHA" >/dev/null 2>&1
if [ -f "$FAKE_KEEP/bundle" ]; then
	rm -rf "$T/unbundled"
	git init -q "$T/unbundled"
	git -C "$T/unbundled" fetch -q "$FAKE_KEEP/bundle" '+refs/*:refs/bundle/*' 2>/dev/null
	git -C "$T/unbundled" checkout -q --detach "$SHA" 2>/dev/null
	if [ ! -e "$T/unbundled/public/dirty.txt" ] && [ "$(cat "$T/unbundled/public/index.html")" = "hello" ] && [ "$(git -C "$T/unbundled" rev-parse HEAD)" = "$SHA" ]; then
		t_pass "C uncommitted changes and untracked files are not in the bundle"
	else
		t_fail "C uncommitted changes and untracked files are not in the bundle" "the bundle carries them"
	fi
else
	t_fail "C the fake docker received no bundle"
fi

make_repo
echo "# local edit" >>"$R/scripts/commit-check/run-checks.sh"
fresh_log
cc run "$SHA" >/dev/null 2>&1
expect_rc "C the runner (scripts/commit-check) differs from the commit -> refused with 2" 2 $?
if ! log_has "CALL create" && ! log_has "CALL build"; then t_pass "C ... nothing was built or run"; else t_fail "C ... nothing was built or run"; fi

make_repo
echo "# local edit" >>"$R/scripts/check-commit.sh"
fresh_log
cc run "$SHA" >/dev/null 2>&1
expect_rc "C scripts/check-commit.sh differs from the commit -> refused with 2" 2 $?

make_repo
echo "extra" >"$R/scripts/commit-check/stray.sh"
fresh_log
cc run "$SHA" >/dev/null 2>&1
expect_rc "C an untracked file under scripts/commit-check -> refused with 2" 2 $?

make_repo
(cd "$R" && git rm -q scripts/commit-check/checks.list && git commit -qm "no list")
SHA3="$(git -C "$R" rev-parse HEAD)"
fresh_log
cc run "$SHA3" >/dev/null 2>&1
expect_rc "C a commit without checks.list -> refused with 2" 2 $?

make_repo
fresh_log
FAKE_EXISTING_CONTAINER="metal-commit-check-$(printf '%s' "$SHA" | cut -c1-12)" cc run "$SHA" >/dev/null 2>&1
expect_rc "C a container of the same name already exists -> refused with 2" 2 $?
if ! grep -q '^CALL rm' "$FAKE_LOG" && ! log_has "CALL create"; then t_pass "C ... it is neither removed nor replaced"; else t_fail "C ... it is neither removed nor replaced"; fi

# ============================================================================
# D. the container is given the bundle and nothing else
# ============================================================================
make_repo
fresh_log
cc run "$SHA" >/dev/null 2>&1
create_args="$(awk '/^CALL create/{on=1; next} /^CALL /{on=0} on' "$FAKE_LOG")"
mounts="$(printf '%s\n' "$create_args" | grep -c '^ARG --mount$')"
volumes="$(printf '%s\n' "$create_args" | grep -cE '^ARG (-v|--volume)')"
expect_rc "D exactly one --mount" 1 "$mounts"
expect_rc "D no -v / --volume" 0 "$volumes"
if printf '%s\n' "$create_args" | grep -E '^ARG type=bind,source=.*repo\.bundle,target=/bundle/repo\.bundle,readonly$' >/dev/null; then
	t_pass "D the one mount is the bundle file, read-only"
else
	t_fail "D the one mount is the bundle file, read-only" "$(printf '%s' "$create_args" | grep -i mount -A1 | tr '\n' ' ')"
fi
if ! printf '%s\n' "$create_args" | grep -qiE 'docker\.sock|privileged|--pid|--network=host|--net=host'; then
	t_pass "D no docker.sock, no privileged, no host pid/network"
else
	t_fail "D no docker.sock, no privileged, no host pid/network"
fi
if printf '%s\n' "$create_args" | grep -qx 'ARG --init'; then t_pass "D --init is given"; else t_fail "D --init is given"; fi
if printf '%s\n' "$create_args" | grep -qx "ARG metal-commit-check-$(printf '%s' "$SHA" | cut -c1-12)"; then
	t_pass "D the container name is metal-commit-check-<12 chars>"
else
	t_fail "D the container name is metal-commit-check-<12 chars>"
fi
removed="$(awk '/^CALL rm/{on=1; next} /^CALL /{on=0} on' "$FAKE_LOG" | grep '^ARG ' | grep -v '^ARG rm$' | tr '\n' ' ')"
case "$removed" in
*"metal-commit-check-"*) t_pass "D only our own container is removed" ;;
*) t_fail "D only our own container is removed" "$removed" ;;
esac

# ============================================================================
# E. --only: not a pass record; writes nothing, deletes nothing
# ============================================================================
make_repo
mkdir -p "$REC"
echo '{"marker":"keep"}' >"$REC/record.json"
printf 'beta\t0\t2\nCOMPLETE\n' >"$T/r-only.tsv"
FAKE_RESULTS="$T/r-only.tsv" cc run "$SHA" --only=beta >"$T/out-only.txt" 2>&1
expect_rc "E --only with a passing check exits 0" 0 $?
if [ "$(cat "$REC/record.json")" = '{"marker":"keep"}' ] && [ ! -e "$REC/run.log" ]; then
	t_pass "E --only neither wrote nor deleted a record"
else
	t_fail "E --only neither wrote nor deleted a record"
fi
if grep -q "NOT a pass record" "$T/out-only.txt"; then t_pass "E --only says it is not a pass record"; else t_fail "E --only says it is not a pass record"; fi
if grep -qx 'ARG --only=beta' "$FAKE_LOG"; then t_pass "E --only is handed to the container"; else t_fail "E --only is handed to the container"; fi
printf 'beta\t3\t2\nCOMPLETE\n' >"$T/r-only-bad.tsv"
FAKE_RESULTS="$T/r-only-bad.tsv" cc run "$SHA" --only=beta >/dev/null 2>&1
expect_rc "E --only with a failing check exits 1" 1 $?
rm -rf "$REC"
FAKE_RESULTS="$T/r-only.tsv" cc run "$SHA" --only=beta >/dev/null 2>&1
if [ ! -e "$REC/record.json" ]; then t_pass "E --only on a commit with no record leaves none"; else t_fail "E --only on a commit with no record leaves none"; fi

# ============================================================================
# F. run-checks.sh for real (inside no container: paths are overridden)
# ============================================================================
make_rc_repo() { # <checks.list content (printf format)> [package-lock tweak]
	rm -rf "$T/rc" "$T/rc-work"
	mkdir -p "$T/rc/scripts/commit-check"
	(
		cd "$T/rc" || exit 1
		git init -q
		git symbolic-ref HEAD refs/heads/main
		printf '%b' "$1" >scripts/commit-check/checks.list
		printf '{"name":"x","version":"1.0.0","lockfileVersion":3,"requires":true,"packages":{"":{"name":"x","version":"1.0.0"}}}\n' >package-lock.json
		printf '{"name":"x","version":"1.0.0"}\n' >package.json
		if [ -n "${2:-}" ]; then printf '{"name":"x","version":"1.0.0","dependencies":{"left-pad":"1.3.0"}}\n' >package.json; fi
		git add -A
		git commit -qm rc
		# the same form check-commit.sh makes: one ref of its own, no branch, no HEAD
		git update-ref "refs/commit-check/$(git rev-parse HEAD)" HEAD
		git bundle create "$T/rc.bundle" "refs/commit-check/$(git rev-parse HEAD)" >/dev/null 2>&1
	)
	RC_SHA="$(git -C "$T/rc" rev-parse HEAD)"
}
rc_run() { # <commit> [args]
	COMMIT_CHECK_BUNDLE="$T/rc.bundle" COMMIT_CHECK_WORK="$T/rc-work" COMMIT_CHECK_RESULTS="$T/rc-results.tsv" \
		bash "$SRC/scripts/commit-check/run-checks.sh" "$@"
}

make_rc_repo 'reader\tread -r line; echo "stdin-was:[$line]"\nbroken\techo breaking; exit 7\nlast\ttrue\n'
printf 'line-that-must-not-be-swallowed\n' | rc_run "$RC_SHA" >"$T/rc-out.txt" 2>&1
expect_rc "F run-checks exits 0 after running everything" 0 $?
if [ "$(awk -F'\t' '{print $1 ":" $2}' "$T/rc-results.tsv" | tr '\n' ' ')" = "reader:0 broken:7 last:0 COMPLETE: " ]; then
	t_pass "F a failing check does not stop the rest; its code is kept; COMPLETE is last"
else
	t_fail "F a failing check does not stop the rest" "$(cat "$T/rc-results.tsv" | tr '\t\n' ': ')"
fi
if grep -qF 'stdin-was:[]' "$T/rc-out.txt"; then
	t_pass "F a check's stdin is closed (it reads nothing; the list is not swallowed)"
else
	t_fail "F a check's stdin is closed" "$(grep stdin-was "$T/rc-out.txt")"
fi
if [ "$(tail -n 1 "$T/rc-results.tsv")" = "COMPLETE" ] && [ "$(grep -c COMPLETE "$T/rc-results.tsv")" = "1" ]; then
	t_pass "F COMPLETE appears once, as the last line"
else
	t_fail "F COMPLETE appears once, as the last line"
fi

make_rc_repo 'one\ttrue\ntwo\ttrue\n'
rc_run "$RC_SHA" --only=two >/dev/null 2>&1
if [ "$(awk -F'\t' '{print $1}' "$T/rc-results.tsv" | tr '\n' ' ')" = "two COMPLETE " ]; then
	t_pass "F --only runs just that check"
else
	t_fail "F --only runs just that check" "$(tr '\t\n' ': ' <"$T/rc-results.tsv")"
fi
rc_run "$RC_SHA" --only=nonesuch >/dev/null 2>&1
expect_rc "F --only with an unknown name exits 2" 2 $?
if ! grep -q COMPLETE "$T/rc-results.tsv"; then t_pass "F ... and writes no COMPLETE"; else t_fail "F ... and writes no COMPLETE"; fi

make_rc_repo 'one\ttrue\n' withdep
rc_run "$RC_SHA" >/dev/null 2>&1
rc=$?
if [ "$rc" -ne 0 ] && ! grep -q COMPLETE "$T/rc-results.tsv" && [ ! -s "$T/rc-results.tsv" ]; then
	t_pass "F npm ci failing -> no check is run and no COMPLETE"
else
	t_fail "F npm ci failing -> no check is run and no COMPLETE" "rc=$rc results=$(tr '\t\n' ': ' <"$T/rc-results.tsv")"
fi

make_rc_repo 'one\ttrue\n'
rc_run "0000000000000000000000000000000000000001" >/dev/null 2>&1
rc=$?
if [ "$rc" -ne 0 ] && ! grep -q COMPLETE "$T/rc-results.tsv"; then
	t_pass "F a commit that is not in the bundle -> stops, no COMPLETE"
else
	t_fail "F a commit that is not in the bundle -> stops, no COMPLETE" "rc=$rc"
fi
rc_run >/dev/null 2>&1
expect_rc "F no commit argument -> usage error 2" 2 $?

t_summary "check-commit"
