#!/usr/bin/env bash
# test-internal-links.sh — suite for scripts/commit-check/checks/internal-links.sh and
# the other file-walking checks (json.sh, html.sh) that must not pass when they
# see nothing.
#
# CHAIN: none. Every case builds a throwaway tree under a temp dir and copies the
#        check scripts into it (they find their repo root from their own location).
#
# MUTANTS: COMMIT_CHECK_SRC_ROOT=<dir> uses the check scripts from <dir>.
#
# Usage:  bash tests/commit-check/test-internal-links.sh
# Exit:   0 all pass / 1 any fail

set -u
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="${COMMIT_CHECK_SRC_ROOT:-$REPO_ROOT}"
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"
. "${REPO_ROOT}/tests/lib/assert.sh"

for f in internal-links json html; do
	[ -f "$SRC/scripts/commit-check/checks/$f.sh" ] || { echo "FATAL: missing check $f" >&2; exit 1; }
done
for tool in jq python3; do
	command -v "$tool" >/dev/null 2>&1 || { echo "FATAL: $tool not on PATH" >&2; exit 1; }
done
T="$(tg_make_tmpdir internal-links-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

TREE="$T/tree"
OUT="$T/out.txt"
GOODPAGE='<html lang="en"><head><title>t</title><meta name="viewport" content="x"><link rel="canonical" href="x"></head><body>BODY</body></html>'
new_tree() {
	rm -rf "$TREE"
	mkdir -p "$TREE/scripts/commit-check/checks" "$TREE/public/api" "$TREE/deploy"
	for f in internal-links json html; do cp "$SRC/scripts/commit-check/checks/$f.sh" "$TREE/scripts/commit-check/checks/"; done
	printf '# feeds\napi/feed.json\napi/archive/\ncalendar/\n' >"$TREE/deploy/feed-excludes.txt"
	page index.html ''
}
page() { # <file under public> <body>
	mkdir -p "$(dirname "$TREE/public/$1")"
	printf '%s\n' "${GOODPAGE/BODY/$2}" >"$TREE/public/$1"
}
run_check() { bash "$TREE/scripts/commit-check/checks/$1.sh" >"$OUT" 2>&1; }
want() { # <name> <check> <want rc>
	run_check "$2"
	local rc=$?
	if [ "$rc" = "$3" ]; then t_pass "$1"; else t_fail "$1" "want rc=$3 got rc=$rc: $(tail -3 "$OUT" | tr '\n' '|')"; fi
}

# ---- internal-links ---------------------------------------------------------
new_tree
want "L a tree with only good links is green" internal-links 0

new_tree; page index.html '<a href="/nowhere.html">x</a>'
want "L a link to a missing file, not in the list -> red" internal-links 1

new_tree; page index.html '<a href="/api/feed.json">x</a>'
want "L a listed exact file that is missing -> green" internal-links 0
if grep -q 'forgiven links (listed in deploy/feed-excludes.txt): 1' "$OUT" && grep -q '/api/feed.json' "$OUT"; then
	t_pass "L ... and the count and the path are printed"
else
	t_fail "L ... and the count and the path are printed" "$(cat "$OUT" | tr '\n' '|')"
fi

new_tree; page index.html '<a href="/api/feed.json.bak">x</a>'
want "L an exact line is not a prefix (feed.json.bak) -> red" internal-links 1

new_tree; page index.html '<a href="/api/archive/anchor-1.json">x</a><a href="/calendar/">c</a>'
want "L paths under a listed directory prefix -> green" internal-links 0

new_tree; page index.html '<a href="/calendar-x/index.html">x</a>'
want "L calendar-x/ is not under calendar/ -> red" internal-links 1

new_tree; page index.html '<a href="/docs/calendar/x.html">x</a>'
want "L docs/calendar/ is not under calendar/ (prefix is from the root) -> red" internal-links 1

new_tree; page index.html '<a href="/api/archive/../secret.html">x</a>'
want "L a link with .. whose target does not exist -> red" internal-links 1

new_tree; page other.html ''; page index.html '<a href="/api/../other.html">x</a>'
want "L a link with .. whose target exists -> still red" internal-links 1

new_tree; page index.html '<a href="/calendar/../x">x</a>'
want "L a link with .. under a listed prefix -> red" internal-links 1

new_tree; : >"$TREE/deploy/feed-excludes.txt"; page index.html '<a href="/api/feed.json">x</a>'
want "L an empty list -> red" internal-links 1

new_tree; printf '# only comments\n\n' >"$TREE/deploy/feed-excludes.txt"
want "L a list with no usable line -> red" internal-links 1

new_tree; rm "$TREE/deploy/feed-excludes.txt"
want "L an unreadable (missing) list -> red" internal-links 1
if grep -q "cannot read" "$OUT"; then t_pass "L ... for that reason"; else t_fail "L ... for that reason" "$(tail -2 "$OUT" | tr '\n' '|')"; fi

new_tree; rm "$TREE/public/index.html"
want "L zero HTML files -> red" internal-links 1

new_tree; page index.html '<a href="/sub/">x</a>'; page sub/index.html ''
want "L a directory link resolves to its index.html -> green" internal-links 0

new_tree; page index.html '<a href="/sub/">x</a>'
want "L a directory link without an index.html -> red" internal-links 1

# ---- json and html: nothing to look at is red --------------------------------
new_tree; echo '{"a":1}' >"$TREE/public/data.json"
want "J good json and html -> green" json 0
new_tree; echo '{"a":' >"$TREE/public/data.json"
want "J a broken JSON file -> red" json 1
new_tree; echo '{"a":1}' >"$TREE/public/data.json"; page index.html '<script type="application/ld+json">{bad</script>'
want "J a broken JSON-LD block -> red" json 1
new_tree
want "J no JSON files at all -> red" json 1
new_tree; echo '{"a":1}' >"$TREE/public/data.json"; rm "$TREE/public/index.html"
want "J no HTML files at all -> red" json 1
new_tree; echo '{"a":1}' >"$TREE/public/api/validator.json.tmp"; echo '{bad' >"$TREE/public/api/validator.json"; echo '{"a":1}' >"$TREE/public/data.json"
want "J the two excluded feed files are not parsed -> green" json 0

new_tree
want "H a good page -> green" html 0
new_tree; printf '<html lang="en"><head><meta name="viewport" content="x"></head></html>\n' >"$TREE/public/index.html"
want "H a page with no <title> -> red" html 1
new_tree; printf '<html><head><title>t</title><meta name="viewport" content="x"></head></html>\n' >"$TREE/public/index.html"
want "H a page with no lang -> red" html 1
new_tree; printf '<html lang="en"><head><title>t</title></head></html>\n' >"$TREE/public/index.html"
want "H a page with no viewport -> red" html 1
new_tree; rm "$TREE/public/index.html"
want "H zero HTML files -> red" html 1

t_summary "internal-links"
