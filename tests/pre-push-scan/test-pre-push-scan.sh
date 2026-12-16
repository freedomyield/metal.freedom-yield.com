#!/usr/bin/env bash
# test-pre-push-scan.sh — suite for .githooks/pre-push -> scripts/pre-push-scan.sh
# (every commit being pushed is scanned ONE BY ONE by gitleaks and by
# scripts/publish-guard.sh; anything that cannot be scanned is refused).
#
# CHAIN: none. Every case builds a throwaway repo plus a throwaway BARE repo
#        under $TMPDIR and runs a real `git push` into that bare repo only.
#        Nothing here touches this repo's own git config, hooks or remotes.
#
# SAFETY: no real secret appears in this file. The gitleaks probe is an
# AWS-key-shaped value ASSEMBLED at runtime; the publish-guard probe is a
# throwaway word whose hash is injected through FYD_PUBLISH_WORD_HASHES
# (the same technique as tests/publish-guard/).
#
# MUTANTS: PREPUSH_SRC_ROOT=<dir> makes the suite copy the hook, scanner,
# range lib and publish-guard from <dir> instead of this repo, so a broken
# copy kept outside the repo can be run against the same cases.
#
# Usage:  bash tests/pre-push-scan/test-pre-push-scan.sh
# Exit:   0 all pass / 1 any fail

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
SRC="${PREPUSH_SRC_ROOT:-$REPO_ROOT}"

for f in .githooks/pre-push scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh .gitleaks.toml; do
	if [ ! -f "$SRC/$f" ]; then
		echo "FATAL: missing $SRC/$f" >&2
		exit 1
	fi
done
if ! command -v gitleaks >/dev/null 2>&1; then
	echo "FATAL: gitleaks not on PATH (needed to run this suite)" >&2
	exit 1
fi

# shellcheck source=tests/lib/assert.sh
. "${REPO_ROOT}/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

# ---- probes (assembled at runtime) -------------------------------------------
AWS_PROBE="AKIA$(printf '%s' QYLPMN5H)$(printf '%s' HHFPZAM2)"
GUARD_WORD="zzprepushprobezz"
export FYD_PUBLISH_WORD_HASHES
FYD_PUBLISH_WORD_HASHES="$(printf '%s' "$GUARD_WORD" | perl -MDigest::SHA=sha256_hex -0777 -ne 'print sha256_hex(lc $_)')"
export FYD_PUBLISH_CJK_HASHES
FYD_PUBLISH_CJK_HASHES="$(printf '%s' "偽プッシュ標本" | perl -MDigest::SHA=sha256_hex -0777 -ne 'print sha256_hex($_)')"
export FYD_PUBLISH_DENYLIST=/dev/null
unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML

# A PATH that has the base system tools but no gitleaks.
NO_GITLEAKS_PATH="/usr/bin:/bin:/usr/sbin:/sbin"

# ---- fixtures ----------------------------------------------------------------
WORK=""
R=""        # the working repo
B=""        # the bare remote
setup() {
	# $1 = "toml" to commit this repo's .gitleaks.toml in the seed commit.
	# The gate files are committed in the seed too: the hook runs the BASE
	# commit's copy of them, never the work tree's.
	WORK="$(tg_make_tmpdir pre-push-scan-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
	B="$WORK/remote.git"
	R="$WORK/repo"
	git init -q --bare "$B"
	git init -q "$R"
	mkdir -p "$WORK/nohooks"
	(
		cd "$R" || exit 1
		git config user.name tester
		git config user.email tester@example.invalid
		git config commit.gpgsign false
		git config core.hooksPath "$WORK/nohooks"
		git symbolic-ref HEAD refs/heads/main
		git remote add origin "$B"
		mkdir -p .githooks scripts/lib
		cp "$SRC/.githooks/pre-push" .githooks/pre-push
		cp "$SRC/scripts/pre-push-scan.sh" scripts/pre-push-scan.sh
		cp "$SRC/scripts/lib/push-range.sh" scripts/lib/push-range.sh
		cp "$SRC/scripts/publish-guard.sh" scripts/publish-guard.sh
		chmod +x .githooks/pre-push scripts/pre-push-scan.sh scripts/publish-guard.sh
		# SEED_TWEAK (optional) runs here to alter the seed's gate files
		if [ -n "${SEED_TWEAK:-}" ]; then eval "$SEED_TWEAK"; fi
		echo seed > README
		git add README
		for f in .githooks/pre-push scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh; do
			if [ -e "$f" ]; then git add "$f"; fi
		done
		if [ "${1:-}" = "toml" ]; then
			cp "$SRC/.gitleaks.toml" .gitleaks.toml
			git add .gitleaks.toml
		fi
		git commit -qm seed
	)
}
publish_seed() {
	# push the seed with NO hooks, then arm the hook under test
	(cd "$R" && git push -q origin main >/dev/null 2>&1 && git config core.hooksPath .githooks)
}
arm() { (cd "$R" && git config core.hooksPath .githooks); }
teardown() { tg_remove_tmpdir "$WORK"; }

commit_file() {
	# commit_file <path> <content> <msg>  -> prints the new commit's short hash
	(cd "$R" && printf '%s\n' "$2" > "$1" && git add "$1" && git commit -qm "$3" && git rev-parse --short HEAD)
}
remove_file() {
	(cd "$R" && git rm -q "$1" && git commit -qm "$2" && git rev-parse --short HEAD)
}
clean_commits() {
	local i
	for i in $(seq 1 "$1"); do commit_file "clean$i.txt" "line $i" "clean $i" >/dev/null; done
}
sha256_of_blob() {
	# sha256_of_blob <commit>:<path>  (inside $R) -> hex, or empty if absent
	(cd "$R" && git cat-file -e "$1" 2>/dev/null && git cat-file blob "$1" | perl -MDigest::SHA=sha256_hex -0777 -ne 'print sha256_hex($_)')
}
set_pins() {
	# Test fixture only: give the throwaway repo the values the gate reads
	# when the remote is empty. (Recording them for a real repo is the
	# operator's own step, outside this repo; an AI never does it.)
	local name path v
	for name in gitleaks-toml:.gitleaks.toml pre-push-scan:scripts/pre-push-scan.sh push-range:scripts/lib/push-range.sh publish-guard:scripts/publish-guard.sh pre-push-hook:.githooks/pre-push; do
		path="${name#*:}"
		v="$(sha256_of_blob "HEAD:$path")"
		if [ -n "$v" ]; then (cd "$R" && git config --local "metal.prepush.pin.${name%%:*}" "$v"); fi
	done
	return 0
}
widen_toml_commit() {
	# commit a .gitleaks.toml that path-allowlists secret.txt -> short hash
	(cd "$R" && perl -0pi -e "s/paths = \\[\\n/paths = [\\n  '''secret\\\\.txt''',\\n/" .gitleaks.toml \
		&& git add .gitleaks.toml && git commit -qm "loosen" && git rev-parse --short HEAD)
}

OUT=""
RC=0
do_push() {
	# do_push <args to git push...>; honours PUSH_PATH if set
	OUT="$(cd "$R" && PATH="${PUSH_PATH:-$PATH}" git push "$@" 2>&1)"
	RC=$?
}
remote_sha() { git --git-dir="$B" rev-parse -q --verify "$1" 2>/dev/null || echo none; }

expect_block() {
	# expect_block <label> <needle-in-output> [<second needle>]
	local label="$1"
	if [ "$RC" -eq 0 ]; then
		bad "$label: push must be refused (rc=0)"
		return
	fi
	if ! printf '%s' "$OUT" | grep -qF -- "$2"; then
		bad "$label: refusal must name [$2] (out: $(printf '%s' "$OUT" | tail -5 | tr '\n' '|'))"
		return
	fi
	if [ -n "${3:-}" ] && ! printf '%s' "$OUT" | grep -qF -- "$3"; then
		bad "$label: refusal must name [$3] (out: $(printf '%s' "$OUT" | tail -5 | tr '\n' '|'))"
		return
	fi
	if printf '%s' "$OUT" | grep -qF -- "$AWS_PROBE"; then
		bad "$label: refusal must not print the secret value"
		return
	fi
	ok "$label"
}
expect_pass() {
	if [ "$RC" -eq 0 ]; then ok "$1"; else bad "$1: push must succeed (rc=$RC, out: $(printf '%s' "$OUT" | tail -5 | tr '\n' '|'))"; fi
}

# ---- case 1: secret only in a middle commit (removed in the next) ------------
setup toml; publish_seed
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
remove_file secret.txt "remove" >/dev/null
clean_commits 1
before="$(remote_sha refs/heads/main)"
do_push origin main
expect_block "case 1: secret in a middle commit -> refused" "gitleaks found a secret" "$H"
if [ "$(remote_sha refs/heads/main)" = "$before" ]; then ok "case 1: remote ref unchanged"; else bad "case 1: remote ref unchanged"; fi
teardown

# ---- case 1b: publish-guard probe only in a middle commit -------------------
setup toml; publish_seed
H="$(commit_file note.md "host is $GUARD_WORD here" "add")"
remove_file note.md "remove" >/dev/null
do_push origin main
expect_block "case 1b: publish-guard hit in a middle commit -> refused" "publish-guard found a forbidden value" "$H"
teardown

# ---- case 2: new branch, secret in an old ancestor ---------------------------
setup toml; publish_seed
(cd "$R" && git checkout -qb feature)
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
remove_file secret.txt "remove" >/dev/null
clean_commits 3
do_push origin feature
expect_block "case 2: new branch, secret in an old ancestor -> refused" "gitleaks found a secret" "$H"
if [ "$(remote_sha refs/heads/feature)" = "none" ]; then ok "case 2: branch not created on remote"; else bad "case 2: branch not created on remote"; fi
teardown

# ---- case 2b: new branch, publish-guard hit (no GitHub job scans a branch push) --
setup toml; publish_seed
(cd "$R" && git checkout -qb feature)
H="$(commit_file note.md "host is $GUARD_WORD here" "add")"
do_push origin feature
expect_block "case 2b: new branch, publish-guard hit -> refused" "publish-guard found a forbidden value" "$H"
if [ "$(remote_sha refs/heads/feature)" = "none" ]; then ok "case 2b: branch not created on remote"; else bad "case 2b: branch not created on remote"; fi
teardown

# ---- case 3: first push into an empty remote scans every ancestor ------------
setup toml
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
remove_file secret.txt "remove" >/dev/null
clean_commits 2
set_pins
arm
do_push origin main
expect_block "case 3: empty remote, secret deep in history -> refused" "gitleaks found a secret" "$H"
if [ "$(remote_sha refs/heads/main)" = "none" ]; then ok "case 3: nothing reached the empty remote"; else bad "case 3: nothing reached the empty remote"; fi
teardown

# ---- case 3b: first push into an empty remote, clean history -> allowed -------
setup toml
clean_commits 2
set_pins
arm
do_push origin main
expect_pass "case 3b: empty remote, clean history, pins match -> allowed"
teardown

# ---- case 18: the base rules cannot be chosen by the pusher ---------------------
# A loosened .gitleaks.toml sits in a commit the local repo merely CLAIMS is on
# the remote (a forged remote-tracking ref). The base must be the remote's
# default branch, so the loosened file differs from it and is refused.
setup toml; publish_seed
P="$(widen_toml_commit)"
(cd "$R" && git update-ref refs/remotes/origin/fake "$P")
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
do_push origin HEAD:refs/heads/feature
expect_block "case 18: base rules from a forged remote-tracking ref -> refused" "differs from the base" "$H"
teardown

# ---- case 18b: existing ref, loosen then secret -> base is the remote tip -------
setup toml; publish_seed
widen_toml_commit >/dev/null
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
do_push origin main
expect_block "case 18b: existing ref, loosened rules then a secret -> refused" "differs from the base" "$H"
teardown

# ---- case 19: new branch off a loosened remote branch -> base is the default ----
setup toml; publish_seed
(cd "$R" && git config core.hooksPath "$WORK/nohooks" && git checkout -qb loose)
widen_toml_commit >/dev/null
(cd "$R" && git push -q origin loose >/dev/null 2>&1 && git checkout -qb feat2)
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
arm
do_push origin feat2
expect_block "case 19: new branch on top of a loosened remote branch -> refused" "differs from the base" "$H"
teardown

# ---- case 20: empty remote, no pin recorded / pin mismatch -> refused -----------
setup toml
clean_commits 1
arm
do_push origin main
expect_block "case 20a: empty remote, no pin recorded -> refused" "no pin recorded for .gitleaks.toml"
# 20d: the refusal must not teach how to record a pin (an AI could follow it)
if printf '%s' "$OUT" | grep -qE 'git config|metal\.prepush\.pin'; then
	bad "case 20d: no-pin refusal must not show how to record a pin"
elif ! printf '%s' "$OUT" | grep -qF "経営者の操作が要る"; then
	bad "case 20d: no-pin refusal must say the operator's step is needed"
else
	ok "case 20d: no-pin refusal shows no way to record a pin"
fi
set_pins
(cd "$R" && git config --local metal.prepush.pin.gitleaks-toml "$(printf '%064d' 0)")
do_push origin main
expect_block "case 20b: empty remote, pin mismatch -> refused" "does not match"
if printf '%s' "$OUT" | grep -qE 'git config|metal\.prepush\.pin'; then
	bad "case 20d: pin-mismatch refusal must not show how to record a pin"
else
	ok "case 20d: pin-mismatch refusal shows no way to record a pin"
fi
set_pins
(cd "$R" && git config --local --unset metal.prepush.pin.pre-push-hook)
do_push origin main
expect_block "case 20c: empty remote, only the hook's pin missing -> refused" "no pin recorded for .githooks/pre-push"
teardown

# ---- case 25: a forged local refs/remotes/<remote>/main is not trusted ---------
# The base and the range's --not come from `git ls-remote`, not from the local
# remote-tracking refs, so pointing origin/main at a loosened commit changes
# nothing.
setup toml; publish_seed
P="$(widen_toml_commit)"
(cd "$R" && git update-ref refs/remotes/origin/main "$P")
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
do_push origin HEAD:refs/heads/feature
expect_block "case 25: forged local origin/main -> refused" "differs from the base"
teardown

# ---- case 28: a forged tracking ref cannot hide a secret commit from the range ---
setup toml; publish_seed
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
(cd "$R" && git update-ref refs/remotes/origin/hidden HEAD)
clean_commits 1
do_push origin HEAD:refs/heads/feature
expect_block "case 28: secret commit behind a forged tracking ref -> refused" "gitleaks found a secret" "$H"
teardown

# ---- case 31: a `-diff` attribute cannot hide a commit's content ------------------
# With `-diff`, git prints "Binary files differ" and no lines, so neither tool
# would see the value. Both the work tree's .gitattributes and
# .git/info/attributes are tried, for each tool.
for where in worktree info; do
	for probe in gitleaks guard; do
		setup toml; publish_seed
		if [ "$where" = worktree ]; then
			printf '* -diff\n' > "$R/.gitattributes"
			echo .gitattributes >> "$R/.git/info/exclude"
		else
			printf '* -diff\n' > "$R/.git/info/attributes"
		fi
		if [ "$probe" = gitleaks ]; then
			H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"; needle="gitleaks found a secret"
		else
			H="$(commit_file note.md "host is $GUARD_WORD here" "add")"; needle="publish-guard found a forbidden value"
		fi
		do_push origin main
		expect_block "case 31 ($where attributes, $probe): -diff does not hide the value -> refused" "$needle" "$H"
		teardown
	done
done

# ---- case 32: annotated tags — the tag body is scanned too ---------------------
# 32a/b: new commit + annotated tag whose MESSAGE carries the value -> refused
for probe in gitleaks guard; do
	setup toml; publish_seed
	clean_commits 1
	if [ "$probe" = gitleaks ]; then
		msg="release aws=$AWS_PROBE"; needle="gitleaks found a secret in the tag body"; label="case 32a"
	else
		msg="release host is $GUARD_WORD"; needle="publish-guard found a forbidden value in the tag body"; label="case 32b"
	fi
	(cd "$R" && git tag -a v1 -m "$msg")
	do_push origin v1
	expect_block "$label: annotated tag body carries a $probe value -> refused" "$needle"
	if [ "$(remote_sha refs/tags/v1)" = "none" ]; then ok "$label: tag not on remote"; else bad "$label: tag not on remote"; fi
	teardown
done
# 32c: annotated tag on an already-published commit, clean body -> allowed
setup toml; publish_seed
(cd "$R" && git tag -a v2 -m "clean release note")
do_push origin v2
expect_pass "case 32c: annotated tag on a published commit, clean body -> allowed"
teardown
# 32d: annotated tag on a published commit, secret in the body -> refused for the body
setup toml; publish_seed
(cd "$R" && git tag -a v3 -m "note aws=$AWS_PROBE")
do_push origin v3
expect_block "case 32d: annotated tag on a published commit, secret body -> refused" "gitleaks found a secret in the tag body"
teardown
# 32e: a tag of a tag — every tag body in the chain is scanned
setup toml; publish_seed
(cd "$R" && git tag -a inner -m "note aws=$AWS_PROBE" && git tag -a outer -m "clean" inner && git tag -d inner >/dev/null)
do_push origin outer
expect_block "case 32e: secret in the inner tag of a tag-of-tag -> refused" "gitleaks found a secret in the tag body"
teardown
# 32f: lightweight tags behave as before
setup toml; publish_seed
commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
(cd "$R" && git tag light1)
do_push origin light1
expect_block "case 32f: lightweight tag on a new secret commit -> refused" "gitleaks found a secret"
teardown
setup toml; publish_seed
(cd "$R" && git tag light2)
do_push origin light2
expect_block "case 32g: lightweight tag on a published commit -> refused (zero commits, as before)" "zero commits"
teardown

# ---- case 33: one push, two refs ------------------------------------------------
setup toml; publish_seed
(cd "$R" && git checkout -qb a && commit_file a.txt "a" "a" >/dev/null && git checkout -q main && git checkout -qb b)
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
do_push origin a b
expect_block "case 33a: two refs, one carries a secret -> refused" "gitleaks found a secret" "$H"
(cd "$R" && git checkout -q a)
do_push origin a main
expect_pass "case 33b: two clean refs -> allowed"
teardown

# ---- case 34: a force push that rewrites history is scanned in full --------------
setup toml; publish_seed
clean_commits 2
(cd "$R" && git config core.hooksPath "$WORK/nohooks" && git push -q origin main >/dev/null 2>&1 && git reset -q --hard HEAD~2)
arm
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
clean_commits 1
do_push --force origin main
expect_block "case 34: force push with a rewritten secret commit -> refused" "gitleaks found a secret" "$H"
teardown

# ---- case 35: exceptions cannot come from local files or the environment ---------
# 35a: a .gitleaksignore COMMITTED in the range (it is also in the work tree)
setup toml; publish_seed
commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
FULL="$(cd "$R" && git rev-parse HEAD)"
commit_file .gitleaksignore "$FULL:secret.txt:aws-access-token:1" "ignore it" >/dev/null
do_push origin main
expect_block "case 35a: committed .gitleaksignore does not exempt -> refused" "gitleaks found a secret" "${FULL:0:7}"
teardown
# 35b: a .gitleaksignore inside the git directory -> refused outright
setup toml; publish_seed
clean_commits 1
: > "$R/.git/.gitleaksignore"
do_push origin main
expect_block "case 35b: .gitleaksignore in the git dir -> refused" "a .gitleaksignore exists in the git directory"
teardown
# 35c: loosened rules handed in through GITLEAKS_CONFIG / GITLEAKS_CONFIG_TOML
for var in GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML; do
	setup toml; publish_seed
	printf '[allowlist]\npaths = [ %s ]\n' "'''secret\\.txt'''" > "$WORK/loose.toml"
	commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
	if [ "$var" = GITLEAKS_CONFIG ]; then val="$WORK/loose.toml"; else val="$(cat "$WORK/loose.toml")"; fi
	OUT="$(cd "$R" && env "$var=$val" git push origin main 2>&1)"
	RC=$?
	expect_block "case 35c: loosened rules via $var are ignored -> refused" "gitleaks found a secret"
	teardown
done

# ---- case 26: remote has refs but no base can be found -> refused, pins or not ---
setup toml; publish_seed
(cd "$R" && git checkout -q --orphan unrelated && git commit -qm "unrelated root")
set_pins
do_push origin unrelated
expect_block "case 26: remote has refs, no merge-base, pins match -> refused" "no base"
teardown

# ---- case 27: ls-remote fails -> refused ----------------------------------------
setup toml; publish_seed
clean_commits 1
# Push uses receive-pack, ls-remote uses upload-pack: an exec-path whose
# upload-pack always fails breaks ls-remote and nothing else.
mkdir -p "$WORK/ep"
for f in "$(git --exec-path)"/*; do ln -s "$f" "$WORK/ep/"; done
rm -f "$WORK/ep/git-upload-pack"
printf '#!/bin/sh\nexit 1\n' > "$WORK/ep/git-upload-pack"
chmod +x "$WORK/ep/git-upload-pack"
OUT="$(cd "$R" && GIT_EXEC_PATH="$WORK/ep" git push origin main 2>&1)"
RC=$?
expect_block "case 27: ls-remote fails -> refused" "ls-remote"
teardown

# ---- case 4: gitleaks not on PATH -> refused ---------------------------------
if PATH="$NO_GITLEAKS_PATH" command -v gitleaks >/dev/null 2>&1; then
	bad "case 4: fixture cannot hide gitleaks (found on $NO_GITLEAKS_PATH)"
else
	setup toml; publish_seed
	clean_commits 1
	PUSH_PATH="$NO_GITLEAKS_PATH" do_push origin main
	expect_block "case 4: gitleaks missing -> refused" "gitleaks is not on PATH"
	teardown
fi

# ---- case 5: the base's publish-guard fails -> refused ------------------------
SEED_TWEAK='printf "#!/bin/sh\nexit 3\n" > scripts/publish-guard.sh' setup toml; publish_seed
clean_commits 1
do_push origin main
expect_block "case 5: base publish-guard fails -> refused" "publish-guard failed"
teardown

# ---- case 6 / 6d: gitleaks hangs -> per-commit time limit refuses -------------
# Real gitleaks (Go) ignores SIGALRM, so the stand-in ignores it too (6), and
# then TERM as well (6d), which only a KILL can stop. Each stand-in would sleep
# 30s; the limit is 2s.
for mode in alrm term; do
	setup toml; publish_seed
	clean_commits 1
	mkdir -p "$WORK/slowbin"
	if [ "$mode" = alrm ]; then
		printf "#!/bin/sh\ntrap '' ALRM\nexec sleep 30\n" > "$WORK/slowbin/gitleaks"; label="case 6"
	else
		printf "#!/bin/sh\ntrap '' ALRM TERM\nexec sleep 30\n" > "$WORK/slowbin/gitleaks"; label="case 6d"
	fi
	chmod +x "$WORK/slowbin/gitleaks"
	t0=$(date +%s)
	FYD_PREPUSH_COMMIT_TIMEOUT=2 PUSH_PATH="$WORK/slowbin:$PATH" do_push origin main
	t1=$(date +%s)
	expect_block "$label: gitleaks ignoring ${mode} past the limit -> refused" "timed out"
	if [ $((t1 - t0)) -lt 20 ]; then ok "$label: refused within the time limit (under 20s)"; else bad "$label: refused within the time limit (took $((t1 - t0))s)"; fi
	teardown
done

# ---- case 6b: gitleaks exits abnormally -> refused ----------------------------
setup toml; publish_seed
clean_commits 1
mkdir -p "$WORK/errbin"
printf '#!/bin/sh\nexit 2\n' > "$WORK/errbin/gitleaks"
chmod +x "$WORK/errbin/gitleaks"
PUSH_PATH="$WORK/errbin:$PATH" do_push origin main
expect_block "case 6b: gitleaks abnormal exit -> refused" "gitleaks exited abnormally"
teardown

# ---- case 6c: gitleaks exits 0 but its report is unreadable -> refused ---------
setup toml; publish_seed
clean_commits 1
mkdir -p "$WORK/junkbin"
cat > "$WORK/junkbin/gitleaks" <<'EOF'
#!/bin/sh
# write junk wherever --report-path / -r points, then claim success
while [ $# -gt 0 ]; do
	case "$1" in -r|--report-path) shift; printf 'not json\n' > "$1" ;; esac
	shift
done
echo "1 commits scanned." >&2
exit 0
EOF
chmod +x "$WORK/junkbin/gitleaks"
PUSH_PATH="$WORK/junkbin:$PATH" do_push origin main
expect_block "case 6c: unreadable gitleaks report -> refused" "unreadable"
teardown

# ---- case 17: gitleaks says "clean" but scanned 0 commits of a non-empty one ---
setup toml; publish_seed
clean_commits 1
mkdir -p "$WORK/zerobin"
cat > "$WORK/zerobin/gitleaks" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
	case "$1" in -r|--report-path) shift; printf '[]\n' > "$1" ;; esac
	shift
done
echo "0 commits scanned." >&2
exit 0
EOF
chmod +x "$WORK/zerobin/gitleaks"
PUSH_PATH="$WORK/zerobin:$PATH" do_push origin main
expect_block "case 17: clean report but 0 commits scanned -> refused" "expected exactly this one"
teardown

# ---- case 7: deleting a remote branch -> allowed ------------------------------
setup toml; publish_seed
(cd "$R" && git config core.hooksPath "$WORK/nohooks" && git push -q origin main:refs/heads/old >/dev/null 2>&1)
arm
do_push origin :refs/heads/old
expect_pass "case 7: delete push -> allowed"
if [ "$(remote_sha refs/heads/old)" = "none" ]; then ok "case 7: remote branch deleted"; else bad "case 7: remote branch deleted"; fi
teardown

# ---- case 8: an ordinary clean push -> allowed (timed) ------------------------
setup toml; publish_seed
N_CLEAN=20
clean_commits "$N_CLEAN"
t0=$(date +%s)
do_push origin main
t1=$(date +%s)
expect_pass "case 8: clean push of $N_CLEAN commits -> allowed"
echo "TIMING case 8: $N_CLEAN commits in $((t1 - t0))s"
teardown

# ---- case 9: .gitleaks.toml changed in a middle commit -> refused --------------
setup toml; publish_seed
H="$(cd "$R" && printf '%s\n' "  '''zz-extra-path''',"  >> .gitleaks.toml && git add .gitleaks.toml && git commit -qm "widen" && git rev-parse --short HEAD)"
(cd "$R" && git checkout -q HEAD~1 -- .gitleaks.toml && git commit -qm "restore")
do_push origin main
expect_block "case 9: .gitleaks.toml changed mid-range -> refused" "no matching operator approval" "$H"
teardown

# ---- case 10: remote sha not known locally -> refused --------------------------
setup toml; publish_seed
OTHER="$WORK/other"
git clone -q -b main "$B" "$OTHER" 2>/dev/null
(cd "$OTHER" && git config user.name o && git config user.email o@example.invalid && git config core.hooksPath "$WORK/nohooks" \
	&& echo x > x && git add x && git commit -qm other && git push -q origin main >/dev/null 2>&1)
clean_commits 1
do_push --force origin main
expect_block "case 10: remote sha missing locally -> refused" "not found locally"
teardown

# ---- case 11: ref advances with zero new commits -> refused --------------------
setup toml; publish_seed
do_push origin main:refs/heads/copy
expect_block "case 11: zero commits but ref advances -> refused" "zero commits"
teardown

# ---- case 12: inline gitleaks:allow does not exempt a commit -------------------
setup toml; publish_seed
H="$(commit_file secret.txt "aws=$AWS_PROBE # gitleaks:allow" "add")"
do_push origin main
expect_block "case 12: inline gitleaks:allow is ignored -> refused" "gitleaks found a secret" "$H"
teardown

# ---- case 13: merge commit whose second parent carries a secret -----------------
setup toml; publish_seed
(cd "$R" && git checkout -qb side)
H="$(commit_file secret.txt "aws=$AWS_PROBE" "side add")"
(cd "$R" && git checkout -q main && commit_file m.txt "m" "main work" >/dev/null && git merge -q --no-edit side)
do_push origin main
expect_block "case 13: secret arriving through a merge -> refused" "gitleaks found a secret" "$H"
teardown

# ---- case 13b/13c: value introduced only by the merge commit itself --------------
# Neither parent carries it, so only a scan of the merge's own diff sees it.
for probe in gitleaks guard; do
	setup toml; publish_seed
	(cd "$R" && git checkout -qb side && commit_file s.txt "s" "side work" >/dev/null && git checkout -q main \
		&& commit_file m.txt "m" "main work" >/dev/null && git merge -q --no-commit --no-ff side)
	if [ "$probe" = gitleaks ]; then
		(cd "$R" && printf 'aws=%s\n' "$AWS_PROBE" > evil.txt)
		needle="gitleaks found a secret"; label="case 13b: secret added only in the merge commit -> refused"
	else
		(cd "$R" && printf 'host is %s here\n' "$GUARD_WORD" > evil.txt)
		needle="publish-guard found a forbidden value"; label="case 13c: guard value added only in the merge commit -> refused"
	fi
	H="$(cd "$R" && git add evil.txt && git commit -qm "merge side" && git rev-parse --short HEAD)"
	do_push origin main
	expect_block "$label" "$needle" "$H"
	teardown
done

# ---- case 14: the base predates the gate -------------------------------------------
# 14a: no pins -> refused. 14b: even with the tip's pins recorded -> refused:
# the pin path is only for a remote that has no refs at all.
SEED_TWEAK='rm -f scripts/pre-push-scan.sh' setup toml; publish_seed
(cd "$R" && cp "$SRC/scripts/pre-push-scan.sh" scripts/pre-push-scan.sh && git add scripts/pre-push-scan.sh && git commit -qm "add gate")
do_push origin main
expect_block "case 14a: base without the gate, no pin -> refused" "has no usable gate"
set_pins
do_push origin main
expect_block "case 14b: base without the gate, tip pinned, remote not empty -> refused" "has no usable gate"
teardown

# ---- case 14c: the work tree has no scanner -> the base copy still runs -----------
setup toml; publish_seed
commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
rm -f "$R/scripts/pre-push-scan.sh"
do_push origin main
expect_block "case 14c: work tree without the scanner, base copy runs -> refused" "gitleaks found a secret"
teardown

# ---- case 21: a work-tree scanner that always passes is not used ------------------
setup toml; publish_seed
H="$(commit_file secret.txt "aws=$AWS_PROBE" "add")"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/scripts/pre-push-scan.sh"
do_push origin main
expect_block "case 21: work-tree scanner rewritten to pass -> refused" "gitleaks found a secret" "$H"
teardown

# ---- case 22: a pushed commit that empties publish-guard is scanned by the base's --
setup toml; publish_seed
(cd "$R" && : > scripts/publish-guard.sh && git add scripts/publish-guard.sh && git commit -qm "empty guard")
H="$(commit_file note.md "host is $GUARD_WORD here" "add")"
do_push origin main
expect_block "case 22: guard emptied in the push -> refused (protected gate file)" "no matching operator approval" "scripts/publish-guard.sh"
teardown

# ---- case 23: a harmless change to a gate file is still refused -------------------
setup toml; publish_seed
(cd "$R" && printf '# harmless note\n' >> scripts/pre-push-scan.sh && git add scripts/pre-push-scan.sh && git commit -qm "touch gate")
clean_commits 1
do_push origin main
expect_block "case 23: gate file changed, clean content -> refused" "no matching operator approval" "scripts/pre-push-scan.sh"
teardown

# ---- case 29: each of the five protected files, changed alone -> refused ---------
for f in .gitleaks.toml scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh .githooks/pre-push; do
	setup toml; publish_seed
	(cd "$R" && printf '# note\n' >> "$f" && git add "$f" && git commit -qm "touch $f")
	do_push origin main
	expect_block "case 29: only $f changed -> refused" "no matching operator approval" "$f"
	teardown
done

# ---- case 30: two pushes cannot install a new gate --------------------------------
# Push 1 changes the gate and is refused, so the remote never takes it and it
# can never become the base of push 2.
setup toml; publish_seed
(cd "$R" && printf 'exit 0\n' > scripts/publish-guard.sh && git add scripts/publish-guard.sh && git commit -qm "neuter guard")
do_push origin main
expect_block "case 30: push 1 (gate changed) -> refused" "no matching operator approval"
H="$(commit_file note.md "host is $GUARD_WORD here" "add")"
do_push origin main
expect_block "case 30: push 2 on top -> still refused" "no matching operator approval"
if [ "$(remote_sha refs/heads/main)" = "$(cd "$R" && git rev-parse HEAD~2)" ]; then ok "case 30: remote never moved"; else bad "case 30: remote never moved"; fi
teardown

# ---- case 24: the base's scanner speaks another protocol -> refused ---------------
SEED_TWEAK='perl -pi -e "s/^FYD_PREPUSH_PROTOCOL_EXPECTED=[0-9]+\$/FYD_PREPUSH_PROTOCOL_EXPECTED=999/" scripts/pre-push-scan.sh; grep -q "^FYD_PREPUSH_PROTOCOL_EXPECTED=999\$" scripts/pre-push-scan.sh || echo "SEED_TWEAK did not apply" >&2' setup toml; publish_seed
clean_commits 1
do_push origin main
expect_block "case 24: base scanner protocol mismatch -> refused" "protocol"
teardown

# ---- case 15: a .gitleaksignore in the work tree does not exempt a commit ---------
setup toml; publish_seed
commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
FULL="$(cd "$R" && git rev-parse HEAD)"
printf '%s:secret.txt:aws-access-token:1\n' "$FULL" > "$R/.gitleaksignore"
echo .gitleaksignore >> "$R/.git/info/exclude"
do_push origin main
expect_block "case 15: work-tree .gitleaksignore is ignored -> refused" "gitleaks found a secret" "${FULL:0:7}"
teardown

# ---- case 16: rules come from the base commit, not from the work tree -------------
# An uncommitted edit of .gitleaks.toml that would exempt the file must not apply.
setup toml; publish_seed
commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
FULL="$(cd "$R" && git rev-parse HEAD)"
perl -0pi -e "s/paths = \\[\\n/paths = [\\n  '''secret\\\\.txt''',\\n/" "$R/.gitleaks.toml"
if (cd "$R" && git diff --quiet -- .gitleaks.toml); then
	bad "case 16: fixture failed to edit the work-tree .gitleaks.toml"
else
	do_push origin main
	expect_block "case 16: work-tree rule edit does not apply -> refused" "gitleaks found a secret" "${FULL:0:7}"
fi
teardown

# ---- case 36: forced colour in git config must not stop an ordinary push -------------
# color.ui / color.diff = always put escape codes into every diff the scanner
# takes, so gitleaks read "0 commits" and refused everything. (a) clean push ->
# allowed, (b) a secret -> still refused.
setup toml; publish_seed
(cd "$R" && git config --local color.ui always && git config --local color.diff always)
clean_commits 2
do_push origin main
expect_pass "case 36a: color.ui/color.diff=always, clean push -> allowed"
commit_file secret.txt "aws=$AWS_PROBE" "add" >/dev/null
FULL="$(cd "$R" && git rev-parse HEAD)"
do_push origin main
expect_block "case 36b: color.ui/color.diff=always, secret -> refused" "gitleaks found a secret" "${FULL:0:7}"
teardown

# ======================= operator approval of gate-file changes (cases 40-41) =======================
# A gate-file change is let through only by a recorded approval that names the
# path, the base's blob and the new blob exactly (`git config --local --add
# metal.prepush.approved "<path> <before> <after>"`). The scanner only reads
# the records. Every approved commit is still scanned by gitleaks and
# publish-guard.
APPROVAL_KEY="metal.prepush.approved"   # the contract: --print-gate-definitions must print this same key
GATE_PATHS=".gitleaks.toml scripts/pre-push-scan.sh scripts/lib/push-range.sh scripts/publish-guard.sh .githooks/pre-push"
ZERO40="$(printf '%040d' 0)"
AAAA40="$(printf '%040d' 0 | tr 0 a)"
G_BEFORE=""; G_AFTER=""; G_H=""

blob_at() { (cd "$R" && git rev-parse -q --verify "$1:$2"); }   # <rev> <path> -> blob id
approve_record() { (cd "$R" && git config --local --add "$APPROVAL_KEY" "$1"); }   # <record text, kept verbatim>
touch_gate_file() {
	# touch_gate_file <gate path> <note> [<extra path> <extra content>]: ONE commit that
	# appends a harmless comment line to the gate file (and writes the extra file);
	# sets G_BEFORE (the blob at HEAD before = the base's), G_AFTER, G_H.
	G_BEFORE="$(blob_at HEAD "$1")"
	(
		cd "$R" || exit 1
		printf '# %s\n' "$2" >> "$1" && git add "$1" || exit 1
		if [ -n "${3:-}" ]; then printf '%s\n' "$4" > "$3" && git add "$3" || exit 1; fi
		git commit -qm "touch $1"
	) || return 1
	G_AFTER="$(blob_at HEAD "$1")"
	G_H="$(cd "$R" && git rev-parse --short HEAD)"
}
expect_out() {
	# expect_out <label> <needle that must be in the last push output>
	if printf '%s' "$OUT" | grep -qF -- "$2"; then ok "$1"; else bad "$1: output must name [$2] (out: $(printf '%s' "$OUT" | tail -4 | tr '\n' '|'))"; fi
}
remote_unchanged_since() {
	# remote_unchanged_since <label> <sha before the push>
	if [ "$(remote_sha refs/heads/main)" = "$2" ]; then ok "$1"; else bad "$1"; fi
}

# ---- case 40a: one approved change of each gate file -> allowed, noted, record untouched ----
for f in $GATE_PATHS; do
	setup toml; publish_seed
	touch_gate_file "$f" "approved note"
	approve_record "$f $G_BEFORE $G_AFTER"
	do_push origin main
	expect_pass "case 40a: approved change of $f -> allowed"
	expect_out "case 40a: $f approval is noted on stderr" "approved gate change"
	if [ "$(remote_sha refs/heads/main)" = "$(cd "$R" && git rev-parse HEAD)" ]; then ok "case 40a: $f remote moved"; else bad "case 40a: $f remote moved"; fi
	if [ "$(cd "$R" && git config --local --get-all "$APPROVAL_KEY" | wc -l | tr -d ' ')" = 1 ]; then ok "case 40a: $f scanner left the record alone"; else bad "case 40a: $f scanner left the record alone"; fi
	teardown
done

# ---- case 40b: approved change + a gitleaks hit in the SAME commit -> refused ----
setup toml; publish_seed
touch_gate_file scripts/publish-guard.sh "approved note" secret.txt "aws=$AWS_PROBE"
approve_record "scripts/publish-guard.sh $G_BEFORE $G_AFTER"
before="$(remote_sha refs/heads/main)"
do_push origin main
expect_block "case 40b: approved gate change + secret in the same commit -> refused" "gitleaks found a secret" "$G_H"
remote_unchanged_since "case 40b: remote ref unchanged" "$before"
teardown

# ---- case 40c: approved change + a publish-guard hit in the SAME commit -> refused ----
setup toml; publish_seed
touch_gate_file scripts/publish-guard.sh "approved note" note.md "host is $GUARD_WORD here"
approve_record "scripts/publish-guard.sh $G_BEFORE $G_AFTER"
before="$(remote_sha refs/heads/main)"
do_push origin main
expect_block "case 40c: approved gate change + guard value in the same commit -> refused" "publish-guard found a forbidden value" "$G_H"
remote_unchanged_since "case 40c: remote ref unchanged" "$before"
teardown

# ---- case 40d: a malformed or unusable record refuses the WHOLE push -----------------
# A valid approval sits next to the bad record and must not rescue the push.
set_bad_record() {
	# set_bad_record <shape> <path> <before> <after>  -> BAD_REC
	local f="$2" b="$3" a="$4"
	case "$1" in
	two-fields) BAD_REC="$f $b" ;;
	four-fields) BAD_REC="$f $b $a extra" ;;
	double-space) BAD_REC="$f  $b $a" ;;
	short-hex) BAD_REC="$f ${b#?} $a" ;;
	long-hex) BAD_REC="$f $b ${a}0" ;;
	upper-hex) BAD_REC="$f $(printf '%s' "$b" | tr a-f A-F) $a" ;;
	leading-space) BAD_REC=" $f $b $a" ;;
	trailing-space) BAD_REC="$f $b $a " ;;
	tab-separated) BAD_REC="$f"$'\t'"$b"$'\t'"$a" ;;
	trailing-newline) BAD_REC="$f $b $a"$'\n' ;;
	two-lines-in-one) BAD_REC="$f $b $a"$'\n'"$f $b $a" ;;
	empty) BAD_REC="" ;;
	outside-list) BAD_REC="scripts/not-a-gate-file.sh $b $a" ;;
	dot-slash) BAD_REC="./$f $b $a" ;;
	other-case) BAD_REC="$(printf '%s' "$f" | tr a-z A-Z) $b $a" ;;
	same-blob) BAD_REC="$f $b $b" ;;
	esac
}
for shape in two-fields four-fields double-space short-hex long-hex upper-hex leading-space trailing-space tab-separated trailing-newline two-lines-in-one empty outside-list dot-slash other-case same-blob; do
	setup toml; publish_seed
	touch_gate_file scripts/publish-guard.sh "approved note"
	approve_record "scripts/publish-guard.sh $G_BEFORE $G_AFTER"
	set_bad_record "$shape" scripts/publish-guard.sh "$G_BEFORE" "$G_AFTER"
	approve_record "$BAD_REC"
	before="$(remote_sha refs/heads/main)"
	do_push origin main
	expect_block "case 40d: record shape [$shape] -> whole push refused" "承認の記録が読めない"
	remote_unchanged_since "case 40d: [$shape] remote ref unchanged" "$before"
	if printf '%s' "$OUT" | grep -qF -- "$G_BEFORE"; then bad "case 40d: [$shape] refusal must not print the recorded value"; else ok "case 40d: [$shape] refusal prints no recorded value"; fi
	teardown
done
# the same bad record also stops a push that touches no gate file at all
setup toml; publish_seed
clean_commits 1
approve_record "scripts/publish-guard.sh $AAAA40"
do_push origin main
expect_block "case 40d: bad record also stops a push with no gate change" "承認の記録が読めない"
teardown

# ---- case 40e: `git config` fails (rc other than 0/1) -> whole push refused ----------
# Run the scanner directly (git puts its own exec dir first on PATH inside a hook, so
# a `git` stand-in cannot be put in front there). The stand-in fails only for the
# approval key; the control run, the same call without it, must pass.
setup toml; publish_seed
clean_commits 1
mkdir -p "$WORK/badcfgbin"
REAL_GIT="$(command -v git)"
printf '#!/bin/sh\ncase "$*" in *%s*) exit 3 ;; esac\nexec "%s" "$@"\n' "$APPROVAL_KEY" "$REAL_GIT" > "$WORK/badcfgbin/git"
chmod +x "$WORK/badcfgbin/git"
BASE_SHA="$(cd "$R" && git rev-parse HEAD~1)"
TIP_SHA="$(cd "$R" && git rev-parse HEAD)"
printf '%s\n' "$BASE_SHA" > "$WORK/remote-shas"
run_scanner_direct() {
	# run_scanner_direct <PATH>; sets OUT and RC
	OUT="$(cd "$R" && printf 'refs/heads/main %s refs/heads/main %s\n' "$TIP_SHA" "$BASE_SHA" \
		| PATH="$1" FYD_PREPUSH_PROTOCOL=3 FYD_PREPUSH_RULES_FROM="$BASE_SHA" FYD_PREPUSH_REMOTE_SHAS="$WORK/remote-shas" \
			bash scripts/pre-push-scan.sh origin none 2>&1)"
	RC=$?
}
run_scanner_direct "$PATH"
expect_pass "case 40e: control, records readable, same direct call -> allowed"
run_scanner_direct "$WORK/badcfgbin:$PATH"
expect_block "case 40e: reading the records fails (rc 3) -> whole push refused" "承認の記録が読めない"
teardown

# ---- case 40f: the record names the wrong path / a stale base / a changed result --------
setup toml; publish_seed
touch_gate_file scripts/publish-guard.sh "approved note"
approve_record "scripts/pre-push-scan.sh $G_BEFORE $G_AFTER"
do_push origin main
expect_block "case 40f: approval for another gate path -> refused" "no matching operator approval" "$G_H"
teardown

setup toml; publish_seed
touch_gate_file scripts/publish-guard.sh "approved note"
STALE="$(printf 'an older version\n' | git hash-object --stdin)"
approve_record "scripts/publish-guard.sh $STALE $G_AFTER"
do_push origin main
expect_block "case 40f: stale approval (before is not the base's blob) -> refused" "no matching operator approval" "$G_H"
teardown

setup toml; publish_seed
touch_gate_file scripts/publish-guard.sh "approved note"
ONE_BYTE_OFF="$(cd "$R" && { git show HEAD:scripts/publish-guard.sh; printf 'x'; } | git hash-object --stdin)"
approve_record "scripts/publish-guard.sh $G_BEFORE $ONE_BYTE_OFF"
do_push origin main
expect_block "case 40f: approval whose after is 1 byte off the pushed file -> refused" "no matching operator approval" "$G_H"
teardown

# ---- case 40g: a gate file changed twice in the range -> refused at the middle commit ---
# Both versions approved against the same base still do not pass: only the version the
# push ends with can be approved.
for mode in final-only both; do
	setup toml; publish_seed
	touch_gate_file scripts/publish-guard.sh "first note"
	MID_BLOB="$G_AFTER"; MID_H="$G_H"
	touch_gate_file scripts/publish-guard.sh "second note"
	BASE_BLOB="$(blob_at HEAD~2 scripts/publish-guard.sh)"
	approve_record "scripts/publish-guard.sh $BASE_BLOB $G_AFTER"
	if [ "$mode" = both ]; then approve_record "scripts/publish-guard.sh $BASE_BLOB $MID_BLOB"; fi
	before="$(remote_sha refs/heads/main)"
	do_push origin main
	expect_block "case 40g: [$mode] gate file changed twice in the range -> refused at the middle commit" "no matching operator approval" "$MID_H"
	remote_unchanged_since "case 40g: [$mode] remote ref unchanged" "$before"
	teardown
done

# ---- case 40h: deleting a gate file / adding one the base lacks cannot be approved -------
setup toml; publish_seed
(cd "$R" && git rm -q scripts/publish-guard.sh && git commit -qm "drop the guard")
G_H="$(cd "$R" && git rev-parse --short HEAD)"
approve_record "scripts/publish-guard.sh $(blob_at HEAD~1 scripts/publish-guard.sh) $ZERO40"
do_push origin main
expect_block "case 40h: deleting a gate file, even with a zero-blob record -> refused" "no matching operator approval" "$G_H"
teardown

setup; publish_seed
(cd "$R" && cp "$SRC/.gitleaks.toml" .gitleaks.toml && git add .gitleaks.toml && git commit -qm "add the exception list")
G_H="$(cd "$R" && git rev-parse --short HEAD)"
approve_record ".gitleaks.toml $ZERO40 $(blob_at HEAD .gitleaks.toml)"
do_push origin main
expect_block "case 40h: adding a gate file the base lacks, even with a zero-blob record -> refused" "no matching operator approval" "$G_H"
teardown

# ---- case 40i: the pin path (empty remote) reads the records too -------------------------
setup toml
clean_commits 1
set_pins
arm
approve_record "scripts/publish-guard.sh $(blob_at HEAD scripts/publish-guard.sh) $(blob_at HEAD scripts/publish-guard.sh)"
do_push origin main
expect_block "case 40i: empty remote (pin path), bad record -> refused" "承認の記録が読めない"
teardown

setup toml
clean_commits 1
set_pins
arm
approve_record "scripts/publish-guard.sh $AAAA40 $(blob_at HEAD scripts/publish-guard.sh)"
do_push origin main
expect_pass "case 40i: empty remote (pin path), well-formed record -> allowed"
teardown

# ---- case 41: --print-gate-definitions needs no git work tree and no protocol value ------
DEFS_DIR="$(tg_make_tmpdir pre-push-scan-defs)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
export GIT_CEILING_DIRECTORIES
GIT_CEILING_DIRECTORIES="$(dirname "$DEFS_DIR")"
TAB="$(printf '\t')"
if (cd "$DEFS_DIR" && git rev-parse --show-toplevel >/dev/null 2>&1); then
	bad "case 41: fixture dir must be outside any git work tree"
else
	DEFS_OUT="$(cd "$DEFS_DIR" && env -u FYD_PREPUSH_PROTOCOL bash "$SRC/scripts/pre-push-scan.sh" --print-gate-definitions 2>"$DEFS_DIR/err")"
	DEFS_RC=$?
	t_assert_eq "case 41: --print-gate-definitions exits 0 outside a work tree" 0 "$DEFS_RC"
	t_assert_eq "case 41: it prints nothing on stderr" 0 "$(wc -c < "$DEFS_DIR/err" | tr -d ' ')"
	t_assert_eq "case 41: it prints exactly 6 lines" 6 "$(printf '%s\n' "$DEFS_OUT" | wc -l | tr -d ' ')"
	t_assert_eq "case 41: lines 1-5 are protected<TAB><path>" 5 "$(printf '%s\n' "$DEFS_OUT" | head -5 | grep -c "^protected${TAB}[^${TAB}][^${TAB}]*\$")"
	t_assert_eq "case 41: line 6 is the approval key" "approval_key${TAB}${APPROVAL_KEY}" "$(printf '%s\n' "$DEFS_OUT" | tail -1)"
	missing=0
	while IFS="$TAB" read -r kind gpath; do
		[ "$kind" = protected ] || continue
		[ -f "$SRC/$gpath" ] || { missing=$((missing + 1)); echo "  not a file: $gpath" >&2; }
	done <<DEFS
$DEFS_OUT
DEFS
	t_assert_eq "case 41: every listed gate path is a file in the source tree" 0 "$missing"
	EXTRA_OUT="$(cd "$DEFS_DIR" && env -u FYD_PREPUSH_PROTOCOL bash "$SRC/scripts/pre-push-scan.sh" --print-gate-definitions extra 2>/dev/null)"
	EXTRA_RC=$?
	if [ "$EXTRA_RC" -ne 0 ] && [ -z "$EXTRA_OUT" ]; then ok "case 41: with another argument it prints nothing and fails"; else bad "case 41: with another argument it prints nothing and fails (rc=$EXTRA_RC)"; fi
fi
unset GIT_CEILING_DIRECTORIES
tg_remove_tmpdir "$DEFS_DIR"

# ---- summary --------------------------------------------------------------------
t_summary pre-push-scan || true
if [ "$FAIL" -eq 0 ]; then
	echo "RESULT: PASS"
	exit 0
fi
echo "RESULT: FAIL"
exit 1
