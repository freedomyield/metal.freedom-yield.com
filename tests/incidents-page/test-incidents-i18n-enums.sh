#!/usr/bin/env bash
# test-incidents-i18n-enums.sh — the incidents page must be able to render
# every value the incidents feed is allowed to contain.
#
# CHAIN: none — reads two repo files and compares them. No network, no host.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# This is the VALUE-domain counterpart to the field-name contract checked by
# tests/field-contracts/. Getting the field name right only guarantees the page
# reads the right property; it says nothing about whether the page understands
# the values that property may hold.
#
# 2026-08-06: incidents.schema.v1.json declares severity as the capitalized
# enum ["Critical","Major","Minor","Info"] and status as
# ["open","under_remediation","resolved"], while the old incidents page script keyed its I18N
# tables in lowercase and compared `sev === "critical"`. Every lookup missed.
# Two consequences, neither of which produced an error anywhere:
#
#   * the JA page fell through to the raw English enum value (a locale leak);
#   * `sev === "critical"` never matched, so a Critical or Major incident was
#     rendered with badge-ok — GREEN. The page actively signalled "all fine"
#     for the most serious class of event it exists to report.
#
# scripts/check-field-contracts.py cannot see this class: `severity` IS a real
# field, read under its real name. Only the value domain was wrong. Hence this
# targeted check — narrow enough to have no false positives, which a general
# case-mismatch heuristic would not be (see docs/FIELD_CONTRACTS.md).
#
# 2026-12-07: the page script moved to site/assets/js/ (incidents-model.js maps the
# feed values, i18n/en.js and i18n/ja.js hold the labels). The old script was
# retired; this suite now runs the real model and the real dictionaries.
#
# Usage:
#   bash tests/incidents-page/test-incidents-i18n-enums.sh
#
# Exit codes:
#   0  every enum value in every locale resolves to a label
#   1  some enum value would render unlabelled (or the inputs are unreadable)

set -u

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCHEMA="${REPO_ROOT}/public/api/incidents.schema.v1.json"
CHECK_JS="${REPO_ROOT}/tests/incidents-page/check-incidents-enums.mjs"

for f in "$SCHEMA" "$CHECK_JS"; do
	if [ ! -r "$f" ]; then
		echo "FATAL: not readable: $f" >&2
		exit 1
	fi
done
if ! command -v jq >/dev/null 2>&1 || ! command -v node >/dev/null 2>&1; then
	echo "FATAL: jq and node required" >&2
	exit 1
fi

# shellcheck source=tests/lib/assert.sh
. "$REPO_ROOT/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }

# Enum values straight out of the schema — never a copy kept in this test, so
# adding a severity or status level to the schema makes this suite demand a
# label for it rather than silently passing.
SEVERITIES="$(jq -r '.. | objects | select(.properties.severity?) | .properties.severity.enum[]?' "$SCHEMA")"
STATUSES="$(jq -r '.. | objects | select(.properties.status?) | .properties.status.enum[]?' "$SCHEMA")"

if [ -z "$SEVERITIES" ] || [ -z "$STATUSES" ]; then
	echo "FATAL: could not extract severity/status enums from $SCHEMA" >&2
	exit 1
fi

# check-incidents-enums.mjs <kind> <lang> <value>: feeds one value through the real
# model and looks its label up in the real dictionary ("key<TAB>label").
# A value that lands on the "unknown" key counts as unlabelled (safe side).
check_value() {
	local out
	out="$(node "$CHECK_JS" "$@" 2>/dev/null)" || return 1
	[ "${out%%$'\t'*}" != "unknown" ] || return 1
	printf '%s\n' "${out#*$'\t'}"
}
raw_pair() { node "$CHECK_JS" "$@" 2>/dev/null; }

for loc in en ja; do
	MISSING=""
	for v in $SEVERITIES; do
		check_value severity "$loc" "$v" >/dev/null || MISSING="$MISSING $v"
	done
	[ -z "$MISSING" ] \
		&& ok "$loc: every severity enum value has a label" \
		|| bad "$loc: severity values would render unlabelled:$MISSING"
done

for loc in en ja; do
	MISSING=""
	for v in $STATUSES; do
		check_value status "$loc" "$v" >/dev/null || MISSING="$MISSING $v"
	done
	[ -z "$MISSING" ] \
		&& ok "$loc: every status enum value has a label" \
		|| bad "$loc: status values would render unlabelled:$MISSING"
done

# Case: "Critical" (the feed) and "critical" must land on the same label, and the
# label must not be the "unknown" one (the bug that painted Critical green).
for v in $SEVERITIES; do
	low="$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')"
	A="$(check_value severity en "$v")"
	B="$(check_value severity en "$low")"
	U="$(raw_pair severity en "no-such-level" | cut -f2)"
	if [ -n "$A" ] && [ "$A" = "$B" ] && [ "$A" != "$U" ]; then
		ok "severity $v is case-normalized and is not the unknown label"
	else
		bad "severity $v: feed value, lowercase and unknown label do not line up ('$A' '$B' '$U')"
	fi
done

# A raw enum value must never reach the page: the label for every status is not
# the raw feed value (the page used to show 'under_remediation').
for v in $STATUSES; do
	L="$(check_value status en "$v")"
	[ -n "$L" ] && [ "$L" != "$v" ] \
		&& ok "status $v is shown through its label ('$L'), not raw" \
		|| bad "status $v would be rendered raw or unlabelled ('$L')"
done

# The retired page scripts must not be referenced from tests, site sources or scripts.
OLD_A="assets/incid""ents.js"; OLD_B="assets/jour""nal.js"; OLD_C="assets/net""work.js"
if git -C "$REPO_ROOT" grep -nE "public/(${OLD_A}|${OLD_B}|${OLD_C})" -- tests site scripts ':!tests/incidents-page/test-incidents-i18n-enums.sh' ':!tests/site-assets/test-retired-assets.sh' | grep -q .; then
	bad "a retired page script path is still referenced"
else
	ok "no retired page script path is referenced in tests, site or scripts"
fi

echo
t_summary incidents-i18n-enums
