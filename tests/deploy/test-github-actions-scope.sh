#!/usr/bin/env bash
# Regression test: GitHub Actions is used for the deploy and nothing else
# (docs/OPERATING_MODEL.md W6; docs/superpowers/specs/2026-12-16-test-before-push-design.md).
# The full suite runs on the Mac before the push (scripts/check-commit.sh), so
# the only workflows left are deploy.yml (required) and uptime.yml (optional:
# another lane is moving it; present or absent are both fine).
#   S1 .github/workflows/ holds deploy.yml and, at most, uptime.yml
#   S2 deploy.yml's push trigger: no paths / paths-ignore, branches is [main] only
#   S3 deploy.yml's jobs are exactly secret-scan, publish-guard, deploy
#   S4 the deploy job has needs: [secret-scan, publish-guard]
#   S5 secret-scan and publish-guard have no job-level `if`
#   S6 deploy.yml has no run-all-tests and no npm ci (no test suite on GitHub)
# Env: WORKFLOWS_DIR points at another dir (the mutation tests below use copies).
# Pure awk/grep: no YAML parser, no network.
set -u

DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "${DIR}/../.." && pwd)"

# shellcheck source=../lib/assert.sh
. "${REPO}/tests/lib/assert.sh"
# shellcheck source=../lib/tmpdir-guard.sh
. "${REPO}/tests/lib/tmpdir-guard.sh"

# scope_failures <workflows dir>: one line per violated rule, empty when all hold.
scope_failures() {
	local dir="$1" f="$1/deploy.yml" name
	[ -f "$f" ] || { echo "S1 deploy.yml is missing"; return 0; }

	for name in "$dir"/*; do
		[ -e "$name" ] || continue
		case "$(basename "$name")" in
			deploy.yml | uptime.yml) ;;
			*) echo "S1 unexpected workflow file: $(basename "$name")" ;;
		esac
	done

	# S2: the lines of the `on:` block (up to the next top-level key).
	local on_block
	on_block="$(awk '/^on:/{p=1;next} /^[A-Za-z]/{p=0} p' "$f")"
	printf '%s\n' "$on_block" | grep -qE '^[[:space:]]+(paths|paths-ignore):' \
		&& echo "S2 the push trigger has paths / paths-ignore"
	local branches
	branches="$(printf '%s\n' "$on_block" | grep -E '^[[:space:]]+branches:' | sed -E 's/^[[:space:]]+branches:[[:space:]]*//')"
	[ "$branches" = "[main]" ] || echo "S2 branches is not exactly [main] (got: ${branches:-none})"

	# S3: top-level job keys (two-space indent under jobs:).
	local jobs
	jobs="$(awk '/^jobs:/{p=1;next} /^[A-Za-z]/{p=0} p && /^  [A-Za-z0-9_-]+:[[:space:]]*$/{gsub(/[ :]/,"");print}' "$f" | tr '\n' ' ')"
	[ "$jobs" = "secret-scan publish-guard deploy " ] || echo "S3 jobs are not exactly secret-scan publish-guard deploy (got: ${jobs})"

	# S4 / S5: job-level keys are indented four spaces.
	local needs
	needs="$(job_key "$f" deploy needs)"
	[ "$needs" = "[secret-scan, publish-guard]" ] || echo "S4 deploy needs is not [secret-scan, publish-guard] (got: ${needs:-none})"
	for name in secret-scan publish-guard; do
		[ -z "$(job_key "$f" "$name" if)" ] || echo "S5 job $name has a job-level if"
	done

	# S6: not in comments either way is fine; match code lines only.
	grep -vE '^[[:space:]]*#' "$f" | grep -qE 'run-all-tests' && echo "S6 deploy.yml runs run-all-tests"
	grep -vE '^[[:space:]]*#' "$f" | grep -qE 'npm ci' && echo "S6 deploy.yml runs npm ci"
	return 0
}

# job_key <file> <job> <key>: the value of a four-space-indented key inside the job.
job_key() {
	awk -v job="$2" -v key="$3" '
		/^jobs:/ { inj=1; next }
		inj && /^[A-Za-z]/ { inj=0 }
		inj && $0 ~ "^  " job ":[[:space:]]*$" { cur=1; next }
		inj && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { cur=0 }
		cur && $0 ~ "^    " key ":" { sub("^    " key ":[[:space:]]*", ""); print; exit }
	' "$1"
}

T="$(tg_make_tmpdir gha-scope)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

WF="${WORKFLOWS_DIR:-$REPO/.github/workflows}"

# 1. The real tree.
real="$(scope_failures "$WF")"
if [ -z "$real" ]; then
	t_pass "S1-S6 .github/workflows is deploy.yml (+ optional uptime.yml) with the fixed shape"
else
	t_fail "S1-S6 .github/workflows" "$(printf '%s' "$real" | tr '\n' ';')"
fi

# 2. Mutations: one change in a copy; the matching rule must fire.
mutate() { # <label> <expected rule> <sed-or-shell function name>
	local label="$1" rule="$2" fn="$3" d="$T/$1"
	mkdir -p "$d"
	cp "$WF"/deploy.yml "$d/"
	"$fn" "$d"
	rm -f "$d"/*.bak
	local out
	out="$(scope_failures "$d")"
	if printf '%s\n' "$out" | grep -q "^$rule "; then
		t_pass "mutation $label is caught by $rule"
	else
		t_fail "mutation $label is NOT caught by $rule" "got: $(printf '%s' "$out" | tr '\n' ';')"
	fi
}

m_extra_file() { echo "name: x" > "$1/ci-main.yml"; }
m_paths_ignore() { awk '{print} /^    branches: \[main\]/{print "    paths-ignore:"; print "      - '"'"'docs/**'"'"'"}' "$1/deploy.yml" > "$1/new.yml" && mv "$1/new.yml" "$1/deploy.yml"; }
m_branches() { sed -i.bak "s/^    branches: \[main\]/    branches: [main, dev]/" "$1/deploy.yml"; }
m_extra_job() { printf '\n  tests:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo hi\n' >> "$1/deploy.yml"; }
m_needs() { sed -i.bak "s/needs: \[secret-scan, publish-guard\]/needs: [secret-scan]/" "$1/deploy.yml"; }
m_if_on_gate() { awk '{print} /^    name: gitleaks \(push-to-main gate\)/{print "    if: ${{ vars.DEPLOY_ENABLED == '"'"'true'"'"' }}"}' "$1/deploy.yml" > "$1/new.yml" && mv "$1/new.yml" "$1/deploy.yml"; }
m_run_all() { printf '      - run: bash tests/run-all-tests.sh\n' >> "$1/deploy.yml"; }
m_npm_ci() { printf '      - run: npm ci\n' >> "$1/deploy.yml"; }

mutate extra-workflow S1 m_extra_file
mutate paths-ignore S2 m_paths_ignore
mutate branches S2 m_branches
mutate extra-job S3 m_extra_job
mutate needs S4 m_needs
mutate if-on-gate S5 m_if_on_gate
mutate run-all-tests S6 m_run_all
mutate npm-ci S6 m_npm_ci

# 3. uptime.yml may exist or not: both pass.
d="$T/with-uptime"; mkdir -p "$d"; cp "$WF"/deploy.yml "$d/"; echo "name: u" > "$d/uptime.yml"
[ -z "$(scope_failures "$d")" ] && t_pass "uptime.yml present is allowed" || t_fail "uptime.yml present is allowed"

t_summary github-actions-scope
