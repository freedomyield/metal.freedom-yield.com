#!/usr/bin/env bash
# scripts/commit-check/checks/json.sh — every JSON file under public/ parses, and
# every JSON-LD block inside the HTML parses. Moved from validate.yml's `json`
# job; the one change: finding zero files to look at is red (a check that saw
# nothing proved nothing).
#
# CHAIN: none. PRIME_DIRECTIVE: safe — read-only.
set -u
cd "$(dirname "$0")/../../.." || exit 1

fail=0
json_count=0
while IFS= read -r f; do
	json_count=$((json_count + 1))
	echo "-> $f"
	if ! jq empty "$f" 2>/dev/null; then
		echo "invalid JSON: $f"
		fail=1
	fi
done < <(find public -name '*.json' -not -path '*/api/build.json' -not -path '*/api/validator.json' | sort)

html_count=0
while IFS= read -r f; do
	html_count=$((html_count + 1))
	python3 - "$f" <<'PY' || { echo "invalid JSON-LD block: $f"; fail=1; }
import json, re, sys
src = open(sys.argv[1], encoding="utf-8").read()
for m in re.finditer(r'<script type="application/ld\+json">(.+?)</script>', src, re.S):
    try:
        json.loads(m.group(1))
    except Exception as e:
        print("JSON-LD error:", e)
        sys.exit(1)
PY
done < <(find public -name '*.html' | sort)

echo "json files: $json_count, html files: $html_count"
if [ "$json_count" -eq 0 ] || [ "$html_count" -eq 0 ]; then
	echo "no files to check (json=$json_count html=$html_count): red"
	exit 1
fi
[ "$fail" -eq 0 ]
