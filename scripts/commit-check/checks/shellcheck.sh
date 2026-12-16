#!/usr/bin/env bash
# scripts/commit-check/checks/shellcheck.sh — shellcheck on scripts/ and .githooks/
# (same file set as validate.yml's `shellcheck` job).
#
# Changes from the original: the gate is warning and above (`-S warning`; the
# note tier is not gated). Existing warning-and-above findings are pinned per
# "file, rule" in shellcheck-baseline.tsv (file, rule, count, reason); red when a
# finding is not in the list, when a count is higher than listed, when a list line
# has an empty reason or the wrong shape, when no file was found, or when
# the tool is missing, exits other than 0 or 1 / prints non-JSON.
# A new script is fixed, never added to the list.
#
# CHAIN: none. PRIME_DIRECTIVE: safe — read-only.
set -u
cd "$(dirname "$0")/../../.." || exit 1

BASELINE="scripts/commit-check/shellcheck-baseline.tsv"

if ! command -v shellcheck >/dev/null 2>&1; then
	echo "shellcheck not found: red"
	exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
	echo "jq not found: red"
	exit 1
fi
if [ ! -r "$BASELINE" ]; then
	echo "cannot read $BASELINE: red"
	exit 1
fi

# The list must be well formed: 4 tab-separated non-empty fields, SC rule,
# positive integer count, each (file, rule) once.
bad_shape="$(awk -F'\t' '
	/^#/ || /^$/ { next }
	NF != 4 || $1 == "" || $2 !~ /^SC[0-9]+$/ || $3 !~ /^[1-9][0-9]*$/ || $4 ~ /^[ \t]*$/ { print NR ": " $0; next }
	seen[$1 "\t" $2]++ { print NR ": duplicate " $1 " " $2 }
' "$BASELINE")"
if [ -n "$bad_shape" ]; then
	echo "$BASELINE has malformed lines (file, rule, count, reason; reason required):"
	echo "$bad_shape"
	exit 1
fi

files=()
while IFS= read -r f; do
	files+=("$f")
done < <(find scripts .githooks -type f \( -name '*.sh' -o -path '.githooks/*' \) | sort)
if [ "${#files[@]}" -eq 0 ]; then
	echo "no shell files to check: red"
	exit 1
fi

out="$(mktemp "${TMPDIR:-/tmp}/shellcheck-out.XXXXXX")" || exit 1
trap 'rm -f "$out"' EXIT
shellcheck -x -S warning -f json "${files[@]}" >"$out"
rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
	echo "shellcheck exited $rc (expected 0 or 1): red"
	exit 1
fi
if ! jq -e 'type == "array"' "$out" >/dev/null 2>&1; then
	echo "shellcheck output is not a JSON array: red"
	exit 1
fi

measured="$(jq -r '[.[] | {file, rule: ("SC" + (.code | tostring))}] | group_by([.file, .rule])[] | [.[0].file, .[0].rule, length] | @tsv' "$out")"

echo "files checked: ${#files[@]}"
fail=0
total=0
while IFS=$'\t' read -r file rule count; do
	[ -n "$file" ] || continue
	total=$((total + count))
	allowed="$(awk -F'\t' -v f="$file" -v r="$rule" '$1 == f && $2 == r { print $3 }' "$BASELINE")"
	if [ -z "$allowed" ]; then
		echo "new finding: $file $rule x$count (not in the list)"
		fail=1
	elif [ "$count" -gt "$allowed" ]; then
		echo "more findings than listed: $file $rule x$count (list: $allowed)"
		fail=1
	else
		echo "listed: $file $rule x$count (list: $allowed)"
	fi
done <<<"$measured"
echo "warning-or-above findings: $total"
[ "$fail" -eq 0 ]
