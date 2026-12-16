#!/usr/bin/env bash
# scripts/commit-check/checks/internal-links.sh — every internal href="/..." in
# public/*.html resolves to a file. Moved from validate.yml's `links` job.
#
# Changes from the original:
#   - zero HTML files is red;
#   - a missing target is forgiven only when it is a server-written file listed
#     in deploy/feed-excludes.txt. A line is an exact path under public/ (no
#     trailing slash), or a directory prefix (trailing slash) matched at the
#     START of the path from the public root, as the rsync that reads the same
#     list does. `calendar-x/` and `docs/calendar/` are therefore NOT forgiven;
#   - a link containing `..` is never forgiven (red even when its target exists);
#   - an unreadable list, or one with no usable line, is red;
#   - forgiven links are printed (count and paths).
#
# CHAIN: none. PRIME_DIRECTIVE: safe — read-only.
set -u
cd "$(dirname "$0")/../../.." || exit 1

EXCLUDES_FILE="deploy/feed-excludes.txt"
if [ ! -r "$EXCLUDES_FILE" ]; then
	echo "cannot read $EXCLUDES_FILE: red"
	exit 1
fi
exact=()
prefix=()
while IFS= read -r line || [ -n "$line" ]; do
	case "$line" in
	'' | '#'*) continue ;;
	*/) prefix+=("$line") ;;
	*) exact+=("$line") ;;
	esac
done <"$EXCLUDES_FILE"
if [ "$((${#exact[@]} + ${#prefix[@]}))" -eq 0 ]; then
	echo "$EXCLUDES_FILE has no usable line: red"
	exit 1
fi

is_forgiven() { # <path from the public root>
	local rel="$1" e
	for e in "${exact[@]+"${exact[@]}"}"; do
		[ "$rel" = "$e" ] && return 0
	done
	for e in "${prefix[@]+"${prefix[@]}"}"; do
		case "$rel" in "$e"*) return 0 ;; esac
	done
	return 1
}

fail=0
html_count=0
forgiven=()
while IFS= read -r f; do
	html_count=$((html_count + 1))
	while IFS= read -r href; do
		[ -n "$href" ] || continue
		case "$href" in
		*..*)
			echo "link with '..' in $f: $href"
			fail=1
			continue
			;;
		esac
		if [ "$href" = "/" ]; then
			target="public/index.html"
		elif [[ "$href" == */ ]]; then
			target="public${href}index.html"
		else
			target="public${href}"
		fi
		[ -e "$target" ] && continue
		if is_forgiven "${href#/}"; then
			forgiven+=("$href")
			continue
		fi
		echo "broken internal link in $f: $href (expected $target)"
		fail=1
	done < <(grep -oE 'href="(/[^"#?]+)' "$f" | sed -E 's/href="//')
done < <(find public -name '*.html' | sort)

echo "html files: $html_count"
echo "forgiven links (listed in $EXCLUDES_FILE): ${#forgiven[@]}"
if [ "${#forgiven[@]}" -gt 0 ]; then
	printf '%s\n' "${forgiven[@]}" | sort | uniq -c | sed 's/^/  forgiven: /'
fi
if [ "$html_count" -eq 0 ]; then
	echo "no HTML files to check: red"
	exit 1
fi
[ "$fail" -eq 0 ]
