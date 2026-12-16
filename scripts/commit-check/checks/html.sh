#!/usr/bin/env bash
# scripts/commit-check/checks/html.sh — every public HTML file has <title>, a lang
# attribute and a viewport meta. Moved from validate.yml's `html` job (the
# external-link attribute check is its own entry in checks.list); the one
# change: zero HTML files is red.
#
# CHAIN: none. PRIME_DIRECTIVE: safe — read-only.
set -u
cd "$(dirname "$0")/../../.." || exit 1

fail=0
count=0
while IFS= read -r f; do
	count=$((count + 1))
	grep -q '<title>' "$f" || { echo "missing <title>: $f"; fail=1; }
	grep -q '<html lang=' "$f" || { echo "missing lang attribute: $f"; fail=1; }
	grep -q 'name="viewport"' "$f" || { echo "missing viewport meta: $f"; fail=1; }
	grep -q 'rel="canonical"' "$f" || echo "warning: missing canonical link: $f"
done < <(find public -name '*.html' | sort)

echo "html files: $count"
if [ "$count" -eq 0 ]; then
	echo "no HTML files to check: red"
	exit 1
fi
[ "$fail" -eq 0 ]
