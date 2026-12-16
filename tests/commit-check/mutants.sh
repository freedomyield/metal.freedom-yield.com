#!/usr/bin/env bash
# tests/commit-check/mutants.sh — breaks the commit-check scripts one way at a time and
# demands that the matching suite goes red. A mutant that stays green means a suite
# guards nothing there.
#
# CHAIN: none. The broken copies live in a temp dir; the real files are never edited.
# Run it inside the sandbox:
#   /Users/admin/htdocs/00_INFRA_TOOLS/safe-run/bin/safe-run --write <worktree> -- bash tests/commit-check/mutants.sh
#
# Not named test-*.sh, so tests/run-all-tests.sh does not discover it.
# Exit: 0 every mutant was caught / 1 a mutant survived or could not be applied
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
T="$(tg_make_tmpdir commit-check-mutants)" || { echo "FATAL: cannot create a temp dir" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

CC=scripts/check-commit.sh
RC=scripts/commit-check/run-checks.sh
IL=scripts/commit-check/checks/internal-links.sh
SC=scripts/commit-check/checks/shellcheck.sh
JS=scripts/commit-check/checks/json.sh
HT=scripts/commit-check/checks/html.sh
S_CC=tests/commit-check/test-check-commit.sh
S_IL=tests/commit-check/test-internal-links.sh
S_SC=tests/commit-check/test-shellcheck-check.sh
S_ID=tests/commit-check/test-identity-checks.sh
CL=scripts/commit-check/checks.list
ED=scripts/commit-check/checks/identity-ed25519.sh

# The unbroken suites must be green here first, or "caught" would mean nothing
# (a sandbox that makes every suite fail would make every mutant look caught).
for suite in $S_CC $S_IL $S_SC $S_ID; do
	if ! bash "$REPO_ROOT/$suite" >"$T/base.out" 2>&1; then
		echo "BASELINE RED: $suite is not green without a mutation; no mutant was run" >&2
		tail -5 "$T/base.out" >&2
		exit 1
	fi
done
echo "baseline: the four suites are green without a mutation"

survived=0
applied=0
# mutant <name> <suite> <file> <old text> <new text>
mutant() {
	local name="$1" suite="$2" file="$3" old="$4" new="$5" m="$T/m"
	tg_remove_tmpdir_contents "$m"
	mkdir -p "$m/scripts"
	cp "$REPO_ROOT/scripts/check-commit.sh" "$m/scripts/"
	cp -R "$REPO_ROOT/scripts/commit-check" "$m/scripts/"
	if ! python3 - "$m/$file" "$old" "$new" <<'PY'
import sys
p, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(p).read()
if s.count(old) != 1:
    sys.stderr.write("mutation text found %d times (want 1)\n" % s.count(old))
    sys.exit(1)
open(p, "w").write(s.replace(old, new))
PY
	then
		echo "CANNOT APPLY  $name"
		survived=$((survived + 1))
		return
	fi
	applied=$((applied + 1))
	if COMMIT_CHECK_SRC_ROOT="$m" bash "$REPO_ROOT/$suite" >"$T/mut.out" 2>&1; then
		echo "SURVIVED  $name  (suite $suite stayed green)"
		survived=$((survived + 1))
	else
		echo "caught    $name  ($(grep -c '^FAIL' "$T/mut.out") failing case(s))"
	fi
}

# The broken copy is made fresh each time (only the contents of a dir under $T go).
tg_remove_tmpdir_contents() {
	[ -d "$1" ] && find "$1" -mindepth 1 -delete
	return 0
}

# ---- verify: each condition of the table ---------------------------------------
mutant "verify: complete not required" $S_CC $CC '		and (.complete == true)
' ''
mutant "verify: container exit code not required" $S_CC $CC '		and ((.container_exit_code | type) == "number") and (.container_exit_code == 0)
' ''
mutant "verify: commit not compared" $S_CC $CC '(.commit == $c)' 'true'
mutant "verify: check names not compared" $S_CC $CC '		and ([.checks[].name] == $names)
' ''
mutant "verify: check exit codes not required" $S_CC $CC '		and (all(.checks[]; ((.exit_code | type) == "number") and (.exit_code == 0)))' ''
mutant "verify: exit_code accepted as a string" $S_CC $CC '((.exit_code | type) == "number") and (.exit_code == 0)' '((.exit_code | tostring) == "0")'
mutant "verify: container code accepted as a string" $S_CC $CC '((.container_exit_code | type) == "number") and (.container_exit_code == 0)' '((.container_exit_code | tostring) == "0")'
mutant "verify: an empty checks.list passes" $S_CC $CC '	if [ -z "$names" ]; then
		echo "NOT PASS: the commit has no checks.list or it lists no check"
		return 1
	fi
' '	[ -n "$names" ] || names="x"
'
mutant "verify: reads the names from the working tree list" $S_CC $CC 'git -C "$REPO_ROOT" show "$1:$CHECKS_LIST_RELPATH" 2>/dev/null' 'cat "$REPO_ROOT/$CHECKS_LIST_RELPATH"'
mutant "verify: a non-JSON record is not refused" $S_CC $CC '	if ! jq -e . "$record" >/dev/null 2>&1; then
		echo "NOT PASS: the record is not JSON"
		return 1
	fi
' ''
# ---- run -----------------------------------------------------------------------
mutant "run: the old record is not deleted first" $S_CC $CC '		rm -f "$dir/$RECORD_FILE" "$dir/$RUN_LOG_FILE"' '		:'
mutant "run: --only deletes the record" $S_CC $CC '	if [ -z "$only" ]; then
		rm -f "$dir/$RECORD_FILE" "$dir/$RUN_LOG_FILE"' '	if true; then
		rm -f "$dir/$RECORD_FILE" "$dir/$RUN_LOG_FILE"'
mutant "run: a missing COMPLETE line counts as complete" $S_CC $CC '[ -s "$1" ] && [ "$(tail -n 1 "$1")" = "COMPLETE" ]' 'true'
mutant "run: the mount is writable" $S_CC $CC 'target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" >/dev/null' 'target=$CONTAINER_BUNDLE_PATH" \
			"$IMAGE_NAME" "$sha" >/dev/null'
mutant "run: docker.sock is handed over" $S_CC $CC '		docker create --name "$name" --init \
			--mount "type=bind,source=$bundle,target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" >/dev/null ||' '		docker create --name "$name" --init -v /var/run/docker.sock:/var/run/docker.sock \
			--mount "type=bind,source=$bundle,target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" >/dev/null ||'
mutant "run: --init is dropped" $S_CC $CC '		docker create --name "$name" --init \
			--mount "type=bind,source=$bundle,target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" >/dev/null ||' '		docker create --name "$name" \
			--mount "type=bind,source=$bundle,target=$CONTAINER_BUNDLE_PATH,readonly" \
			"$IMAGE_NAME" "$sha" >/dev/null ||'
mutant "run: a changed runner script is accepted" $S_CC $CC '	if ! git -C "$REPO_ROOT" diff --quiet "$sha" -- $GUARDED_RELPATHS; then' '	if false; then'
mutant "run: an untracked runner file is accepted" $S_CC $CC '	if [ -n "$others" ]; then' '	if false; then'
mutant "run: a commit without checks.list is accepted" $S_CC $CC '	if ! git -C "$REPO_ROOT" cat-file -e "$sha:$CHECKS_LIST_RELPATH" 2>/dev/null; then' '	if false; then'
mutant "run: an existing container of the same name is accepted" $S_CC $CC '	if docker container inspect "$name" >/dev/null 2>&1; then' '	if false; then'
mutant "run: a passing commit is run again" $S_CC $CC '	if [ -z "$only" ] && [ -f "$dir/$RECORD_FILE" ] && verify_record "$sha" >/dev/null; then' '	if false; then'
mutant "run: the container exit code is not recorded" $S_CC $CC '--argjson container_exit_code "$run_status"' '--argjson container_exit_code 0'
mutant "run: the bundle is not the commit's history" $S_CC $CC 'git -C "$REPO_ROOT" bundle create "$2" "$BUNDLE_REF" >/dev/null 2>&1' 'tar -cf - -C "$REPO_ROOT" . 2>/dev/null | cat >"$2"'
mutant "run: the run.log is not kept" $S_CC $CC '| tee "$dir/$RUN_LOG_FILE"' '| cat'
# ---- run-checks.sh -----------------------------------------------------------------
mutant "run-checks: a check keeps the list's stdin" $S_CC $RC '	bash -c "$cmd" </dev/null
' '	bash -c "$cmd"
'
mutant "run-checks: stops at the first failing check" $S_CC $RC '	printf '"'"'%s\t%s\t%s\n'"'"' "$name" "$rc" "$((SECONDS - started))" >>"$RESULTS_FILE"' '	printf '"'"'%s\t%s\t%s\n'"'"' "$name" "$rc" "$((SECONDS - started))" >>"$RESULTS_FILE"
	[ "$rc" -eq 0 ] || break'
mutant "run-checks: checks run after npm ci failed" $S_CC $RC 'if ! npm ci --no-audit --no-fund </dev/null; then' 'if false; then'
mutant "run-checks: clones a bundle that has no branch (empty repo)" $S_CC $RC 'git init --quiet "$WORK_DIR" || exit 1
# The bundle carries one ref of the runner'"'"'s own making; take every ref it has.
git -C "$WORK_DIR" fetch --quiet "$BUNDLE_PATH" '"'"'+refs/*:refs/bundle/*'"'"' || exit 1' 'git clone --quiet --no-checkout "$BUNDLE_PATH" "$WORK_DIR" || exit 1'
mutant "run-checks: the result code is not kept" $S_CC $RC '"$name" "$rc" "$((SECONDS - started))"' '"$name" 0 "$((SECONDS - started))"'
mutant "run-checks: an unknown --only name still ends COMPLETE" $S_CC $RC 'if [ -n "$only" ] && [ "$ran" -eq 0 ]; then' 'if false; then'
# ---- internal-links ---------------------------------------------------------------
mutant "internal-links: a link with .. is not refused" $S_IL $IL '		*..*)' '		NEVERMATCH)'
mutant "internal-links: prefix matched anywhere in the path" $S_IL $IL 'case "$rel" in "$e"*) return 0 ;; esac' 'case "$rel" in *"$e"*) return 0 ;; esac'
mutant "internal-links: an exact line works as a prefix" $S_IL $IL '[ "$rel" = "$e" ] && return 0' '[[ "$rel" == "$e"* ]] && return 0'
mutant "internal-links: an empty list is accepted" $S_IL $IL 'if [ "$((${#exact[@]} + ${#prefix[@]}))" -eq 0 ]; then' 'if false; then'
mutant "internal-links: an unreadable list is accepted" $S_IL $IL 'if [ ! -r "$EXCLUDES_FILE" ]; then' 'if false; then'
mutant "internal-links: zero HTML files is green" $S_IL $IL 'if [ "$html_count" -eq 0 ]; then' 'if false; then'
mutant "internal-links: every missing link is forgiven" $S_IL $IL '	if is_forgiven "${href#/}"; then' '	if true; then'
mutant "internal-links: the forgiven count is not printed" $S_IL $IL 'echo "forgiven links (listed in $EXCLUDES_FILE): ${#forgiven[@]}"' ':'
mutant "json: zero JSON files is green" $S_IL $JS 'if [ "$json_count" -eq 0 ] || [ "$html_count" -eq 0 ]; then' 'if [ "$html_count" -eq 0 ]; then'
mutant "json: zero HTML files is green" $S_IL $JS 'if [ "$json_count" -eq 0 ] || [ "$html_count" -eq 0 ]; then' 'if [ "$json_count" -eq 0 ]; then'
mutant "json: a broken JSON-LD block is green" $S_IL $JS '|| { echo "invalid JSON-LD block: $f"; fail=1; }' '|| true'
mutant "html: zero HTML files is green" $S_IL $HT 'if [ "$count" -eq 0 ]; then' 'if false; then'
mutant "html: the viewport is not required" $S_IL $HT "	grep -q 'name=\"viewport\"' \"\$f\" || { echo \"missing viewport meta: \$f\"; fail=1; }" ''
# ---- shellcheck -------------------------------------------------------------------
mutant "shellcheck: a new finding is allowed" $S_SC $SC '		echo "new finding: $file $rule x$count (not in the list)"
		fail=1' '		echo "new finding: $file $rule x$count (not in the list)"
		fail=0'
mutant "shellcheck: a higher count is allowed" $S_SC $SC '		echo "more findings than listed: $file $rule x$count (list: $allowed)"
		fail=1' '		echo "more findings than listed: $file $rule x$count (list: $allowed)"
		fail=0'
mutant "shellcheck: an empty reason is allowed" $S_SC $SC '|| $4 ~ /^[ \t]*$/ {' '|| 0 {'
mutant "shellcheck: a malformed line is allowed" $S_SC $SC 'if [ -n "$bad_shape" ]; then' 'if false; then'
mutant "shellcheck: exit 2 is accepted" $S_SC $SC 'if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then' 'if false; then'
mutant "shellcheck: non-JSON output is accepted" $S_SC $SC "if ! jq -e 'type == \"array\"' \"\$out\" >/dev/null 2>&1; then" 'if false; then'
mutant "shellcheck: a missing shellcheck is accepted" $S_SC $SC 'if ! command -v shellcheck >/dev/null 2>&1; then' 'if false; then'
mutant "shellcheck: zero files is accepted" $S_SC $SC 'if [ "${#files[@]}" -eq 0 ]; then' 'if false; then'
mutant "shellcheck: the note tier is gated" $S_SC $SC 'shellcheck -x -S warning -f json' 'shellcheck -x -S style -f json'
mutant "shellcheck: a missing list is accepted" $S_SC $SC 'if [ ! -r "$BASELINE" ]; then' 'if false; then'
# ---- identity entries ---------------------------------------------------------------
mutant "list: identity-pins row removed" $S_ID $CL 'identity-pins	bash scripts/check-identity-pins.sh --mode=repo
' ''
mutant "list: repo-tests row removed" $S_ID $CL 'repo-tests	bash tests/run-all-tests.sh --verbose
' ''
mutant "list: --require-sig-verify dropped" $S_ID $CL 'check-identity-pq.sh --require-sig-verify' 'check-identity-pq.sh'
mutant "list: identity-pins mode is live" $S_ID $CL '--mode=repo' '--mode=live'
mutant "identity-ed25519: missing files skip instead of red" $S_ID $ED '	echo "identity manifest files missing: red"
	exit 1' '	echo "skipping"
	exit 0'
mutant "identity-ed25519: the signature is not verified" $S_ID $ED '	-s "$SIG" <"$JSON"' '	-s "$SIG" <"$JSON" || true'

echo "applied=$applied survived_or_unapplied=$survived"
[ "$survived" -eq 0 ]
