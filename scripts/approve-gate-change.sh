#!/usr/bin/env bash
# approve-gate-change.sh — the operator's approval tool for a change to the push gate's own files.
#
# Why this exists:
#   The pre-push scanner refuses any push that changes one of the gate's own files (the list comes
#   from the scanner itself). This tool is the only way to let such a change through: the operator,
#   at a real terminal, looks at the full diff and types the first 8 characters of the tip commit's
#   hash. Only then is a record (file, blob before, blob after) written to the local git config key
#   the scanner reads. The scanner still runs gitleaks and publish-guard on every commit afterwards.
#   Design: docs/superpowers/specs/2026-12-03-push-gate-approval-design.md (5.2, 5.5, 7.1, 8).
#
# CHAIN: none — reads the push target with `git ls-remote` (read only) and writes only the approval key
#        of this clone's local git config. Never pushes, fetches, broadcasts or touches any host.
# PRIME_DIRECTIVE: not applicable; no broadcast surface.
#
# Usage (from inside the clone):
#   bash scripts/approve-gate-change.sh <tip>          approve (needs a real terminal: /dev/tty)
#   bash scripts/approve-gate-change.sh --show <tip>   print the summary and the full diff; writes nothing
#   bash scripts/approve-gate-change.sh --list         print the approval records
#   bash scripts/approve-gate-change.sh --clear        delete all approval records
#
# Exit codes:
#   0  approved / nothing to approve / --show, --list, --clear succeeded
#   1  refused or failed (nothing was written)
#   2  usage error
#
# The list of gate files and the name of the config key are NOT written here: they are read from the
# scanner (`--print-gate-definitions`) of the push target's current main (approve / --show) or of the
# working tree (--list / --clear, which can only reduce what is allowed).

set -u

# ---- definitions (the only place for these values) ---------------------------------------------
APPROVE_REMOTE_NAME="origin"
APPROVE_REMOTE_REF="refs/heads/main"
APPROVE_CONFIRM_CHARS=8
APPROVE_SCANNER_PATH="scripts/pre-push-scan.sh"
APPROVE_PRINT_DEFS_FLAG="--print-gate-definitions"
APPROVE_TTY="/dev/tty"
APPROVE_NO_BLOB="none"
# The tool writes only under this key prefix, whatever the scanner prints (never core.* and the like).
APPROVE_KEY_PREFIX="metal.prepush."
APPROVE_RECORD_RE='^([^[:space:]]+) ([0-9a-f]{40}) ([0-9a-f]{40})$'
APPROVE_SHA_RE='^[0-9a-f]{40}$'

# ---- state shared between the steps (set only in the main shell, never inside $( ) ------------
GATE_PATHS=()   # protected files, from the scanner
GATE_KEY=""     # config key of the approval records, from the scanner
BASE=""         # the push target's current main
TIP=""          # the commit to approve
CHANGES=()      # "<path> <blob before> <blob after>" for each gate file that differs
EXISTING=()     # the records already in the config (validated)
SCANNER_TMP=""
RECORDS_TMP=""

approve_refuse() { printf 'approve-gate-change: %s\n' "$*" >&2; }

approve_usage() {
	sed -n '16,26p' "$0" | sed 's/^# \{0,1\}//'
}

# blob_at <commit> <path> — the blob hash of <path> in <commit>, or "none".
blob_at() {
	git rev-parse -q --verify "$1:$2" 2>/dev/null || printf '%s\n' "$APPROVE_NO_BLOB"
}

# parse_gate_definitions <text> — fills GATE_PATHS and GATE_KEY. Anything but protected<TAB>path
# lines (at least one) and exactly one approval_key<TAB>key line is refused.
parse_gate_definitions() {
	local text="$1" line kind value keys=0
	GATE_PATHS=()
	GATE_KEY=""
	[ -n "$text" ] || return 1
	while IFS= read -r line; do
		case "$line" in *$'\t'*) ;; *) return 1 ;; esac
		kind="${line%%$'\t'*}"
		value="${line#*$'\t'}"
		case "$value" in '' | *[[:space:]]*) return 1 ;; esac
		case "$kind" in
			protected) GATE_PATHS+=("$value") ;;
			approval_key)
				case "$value" in "$APPROVE_KEY_PREFIX"?*) ;; *) return 1 ;; esac
				GATE_KEY="$value"
				keys=$((keys + 1)) ;;
			*) return 1 ;;
		esac
	done <<<"$text"
	[ "${#GATE_PATHS[@]}" -ge 1 ] && [ "$keys" -eq 1 ]
}

# read_gate_definitions <base commit> — the definitions from the BASE commit's scanner.
read_gate_definitions() {
	local defs
	SCANNER_TMP="$(mktemp "${TMPDIR:-/tmp}/approve-scanner.XXXXXX")" || return 1
	[ -n "$SCANNER_TMP" ] || return 1
	if ! git show "$1:$APPROVE_SCANNER_PATH" >"$SCANNER_TMP" 2>/dev/null || [ ! -s "$SCANNER_TMP" ] \
		|| ! defs="$(bash "$SCANNER_TMP" "$APPROVE_PRINT_DEFS_FLAG" </dev/null 2>/dev/null)" \
		|| ! parse_gate_definitions "$defs"; then
		approve_refuse "基点の門は承認の道を持っていない（基点の scanner に $APPROVE_PRINT_DEFS_FLAG が無い・形が違う）"
		return 1
	fi
}

# open_terminal — fd 3 = the controlling terminal. Without one (AI, cron, CI) nothing may be written.
open_terminal() {
	if ! { exec 3<>"$APPROVE_TTY"; } 2>/dev/null; then
		approve_refuse "端末を開けない。経営者の端末で打ってください"
		return 1
	fi
}

# resolve_tip <rev> — TIP = the commit to approve.
resolve_tip() {
	TIP="$(git rev-parse -q --verify "$1^{commit}" 2>/dev/null)" || TIP=""
	if ! [[ "$TIP" =~ $APPROVE_SHA_RE ]]; then
		approve_refuse "先端が commit でない: $1"
		return 1
	fi
}

# resolve_remote_base — BASE = the push target's current main, asked of the remote (never a local ref).
resolve_remote_base() {
	local out sha ref count=0
	out="$(git ls-remote "$APPROVE_REMOTE_NAME" "$APPROVE_REMOTE_REF" 2>/dev/null)" || out=""
	BASE=""
	while IFS=$'\t' read -r sha ref; do
		if [ "$ref" = "$APPROVE_REMOTE_REF" ]; then
			BASE="$sha"
			count=$((count + 1))
		fi
	done <<<"$out"
	if [ "$count" -ne 1 ] || ! [[ "$BASE" =~ $APPROVE_SHA_RE ]]; then
		approve_refuse "送り先 $APPROVE_REMOTE_NAME の $APPROVE_REMOTE_REF を取れない"
		return 1
	fi
	if ! git cat-file -e "$BASE^{commit}" 2>/dev/null; then
		approve_refuse "基点が手元に無い。fetch してから（この道具は fetch しない）"
		return 1
	fi
}

# approve_blobs_stay_on_the_way <path> <before> <after> <commits> — 0 when, in every commit of the range,
# <path> is still its "before" or its "after" blob (nothing in between).
approve_blobs_stay_on_the_way() {
	local path="$1" before="$2" after="$3" c mid
	for c in $4; do
		mid="$(blob_at "$c" "$path")"
		if [ "$mid" != "$before" ] && [ "$mid" != "$after" ]; then return 1; fi
	done
	return 0
}

# collect_gate_changes <base> <tip> — CHANGES for each gate file that differs. Refuses a file that is
# added, removed, changed more than once, or changed and changed back on the way (the scanner refuses
# such a middle commit, so approving the range would only get it refused later).
collect_gate_changes() {
	local base="$1" tip="$2" path before after commits
	CHANGES=()
	commits="$(git rev-list "$base..$tip")" || { approve_refuse "git rev-list が失敗"; return 1; }
	for path in "${GATE_PATHS[@]}"; do
		before="$(blob_at "$base" "$path")"
		after="$(blob_at "$tip" "$path")"
		if [ "$before" = "$after" ]; then
			approve_blobs_stay_on_the_way "$path" "$before" "$after" "$commits" \
				|| { approve_refuse "$path を途中で変えて戻している。1 回にまとめてから"; return 1; }
			continue
		fi
		if [ "$before" = "$APPROVE_NO_BLOB" ] || [ "$after" = "$APPROVE_NO_BLOB" ]; then
			approve_refuse "$path は基点か先端に無い。門のファイルを足す・消す承認は作れない"
			return 1
		fi
		approve_blobs_stay_on_the_way "$path" "$before" "$after" "$commits" \
			|| { approve_refuse "$path が途中で 2 回以上変わっている。1 回にまとめてから"; return 1; }
		CHANGES+=("$path $before $after")
	done
}

# approve_neutralise_text — stdin to stdout, read as UTF-8: control characters (C0 except tab and
# newline, DEL, C1), direction-changing characters (U+200E/F, U+202A-202E, U+2066-2069) and bytes that
# are not UTF-8 become "?"; other text, Japanese included, is kept. So a changed file can neither
# repaint nor reorder what the operator reads.
approve_neutralise_text() {
	perl -MEncode -e '
		binmode STDIN; binmode STDOUT; local $/;
		my $in = <STDIN>; $in = "" unless defined $in;
		my $s = Encode::decode("UTF-8", $in, sub { "?" });
		$s =~ s/[\x{0}-\x{8}\x{b}-\x{1f}\x{7f}-\x{9f}\x{200e}\x{200f}\x{202a}-\x{202e}\x{2066}-\x{2069}]/?/g;
		print Encode::encode("UTF-8", $s);'
}

# show_gate_change_summary <fd> — tip, base, before -> after per file, then the full diff (--text: a file
# with a NUL byte or marked -diff is shown as text too, never as "Binary files differ").
show_gate_change_summary() {
	local fd="$1" line path before after
	local paths=() rcs=()
	printf '先端 %s\n基点 %s\n' "$TIP" "$BASE" >&"$fd"
	for line in "${CHANGES[@]}"; do
		read -r path before after <<<"$line"
		paths+=("$path")
		printf '  %s\n    %s -> %s\n' "$path" "${before:0:12}" "${after:0:12}" >&"$fd"
	done
	git --no-pager diff --text --no-color --no-ext-diff --no-textconv "$BASE" "$TIP" -- "${paths[@]}" \
		| approve_neutralise_text >&"$fd"
	rcs=("${PIPESTATUS[@]}")
	[ "${rcs[0]}" -eq 0 ] && [ "${rcs[1]}" -eq 0 ]
}

# approve_record_is_valid <record> — the same test as the scanner's gate_approval_valid: one line
# "<listed path> <40 hex> <40 hex>" whose two blobs differ.
approve_record_is_valid() {
	local rec="$1"
	[[ "$rec" != *$'\n'* ]] || return 1
	[[ "$rec" =~ $APPROVE_RECORD_RE ]] || return 1
	[ "${BASH_REMATCH[2]}" != "${BASH_REMATCH[3]}" ] || return 1
	gate_path_is_known "${BASH_REMATCH[1]}"
}

# load_gate_records — EXISTING = the records in the config, read value by value (-z) like the scanner;
# any record the scanner would refuse refuses all.
load_gate_records() {
	local rc rec
	EXISTING=()
	RECORDS_TMP="$(mktemp "${TMPDIR:-/tmp}/approve-records.XXXXXX")" || return 1
	[ -n "$RECORDS_TMP" ] || return 1
	git config --local -z --get-all "$GATE_KEY" >"$RECORDS_TMP" 2>/dev/null
	rc=$?
	[ "$rc" -ne 1 ] || return 0
	[ "$rc" -eq 0 ] || { approve_refuse "承認の記録を読めない（git config rc=$rc）"; return 1; }
	while IFS= read -r -d '' rec || [ -n "$rec" ]; do
		if ! approve_record_is_valid "$rec"; then
			approve_refuse "承認の記録が壊れている。--clear で消してから"
			return 1
		fi
		EXISTING+=("$rec")
	done <"$RECORDS_TMP"
}

gate_path_is_known() {
	local p
	for p in "${GATE_PATHS[@]}"; do
		[ "$p" = "$1" ] && return 0
	done
	return 1
}

# approve_is_confirm_match <typed> <tip> — 0 only when <typed> is exactly the first characters of <tip>.
approve_is_confirm_match() {
	local want="${2:0:$APPROVE_CONFIRM_CHARS}"
	if [ -n "$want" ] && [ "$1" = "$want" ]; then return 0; fi
	return 1
}

# confirm_on_terminal <tip> — 0 only when the operator typed exactly the first characters of <tip>.
confirm_on_terminal() {
	local typed=""
	printf '承認するなら、先端の hash の頭 %d 文字を打ってください: ' "$APPROVE_CONFIRM_CHARS" >&3
	IFS= read -r typed <&3 || return 1
	approve_is_confirm_match "$typed" "$1"
}

# approve_is_stale_record <record line> <the base's blob for the record's path> — 0 when the record no
# longer applies: its "before" is not the base's blob (or it has none).
approve_is_stale_record() {
	local rec_path rec_before rec_after
	read -r rec_path rec_before rec_after <<<"$1"
	if [ -z "$rec_before" ] || [ "$rec_before" != "$2" ]; then return 0; fi
	return 1
}

# record_gate_approvals — drops the records whose "before" no longer matches the base, then adds the
# new ones. What to drop is collected and checked first; nothing is deleted while it is being collected.
record_gate_approvals() {
	local line stale_line
	local stale=() have=()
	for line in ${EXISTING[@]+"${EXISTING[@]}"}; do
		if approve_is_stale_record "$line" "$(blob_at "$BASE" "${line%% *}")"; then stale+=("$line"); else have+=("$line"); fi
	done
	for stale_line in ${stale[@]+"${stale[@]}"}; do
		git config --local --unset-all --fixed-value "$GATE_KEY" "$stale_line" || return 1
	done
	for line in "${CHANGES[@]}"; do
		if ! printf '%s\n' ${have[@]+"${have[@]}"} | grep -qxF -- "$line"; then
			git config --local --add "$GATE_KEY" "$line" || return 1
		fi
		printf '承認を記録した: %s\n' "$line"
	done
}

run_approval() {
	local mode="$1" tip_arg="$2"
	if [ "$mode" = approve ]; then open_terminal || return 1; fi
	resolve_tip "$tip_arg" || return 1
	resolve_remote_base || return 1
	if ! git merge-base --is-ancestor "$BASE" "$TIP" 2>/dev/null; then
		approve_refuse "先端が基点の子孫でない（送り先の main の上に載せてから）"
		return 1
	fi
	read_gate_definitions "$BASE" || return 1
	collect_gate_changes "$BASE" "$TIP" || return 1
	if [ "${#CHANGES[@]}" -eq 0 ]; then
		printf '承認するものは無い（門のファイルは基点と同じ）\n'
		return 0
	fi
	if [ "$mode" = show ]; then show_gate_change_summary 1; return; fi
	load_gate_records || return 1
	show_gate_change_summary 3 || { approve_refuse "差分を作れない"; return 1; }
	if ! confirm_on_terminal "$TIP"; then
		approve_refuse "打った文字が合わない・読めない。何も書いていない"
		return 1
	fi
	record_gate_approvals
}

# run_records <list|clear> — the key comes from the WORKING TREE's scanner; this only reads or reduces.
run_records() {
	local mode="$1" defs out rc
	if [ ! -f "$APPROVE_SCANNER_PATH" ] \
		|| ! defs="$(bash "$APPROVE_SCANNER_PATH" "$APPROVE_PRINT_DEFS_FLAG" </dev/null 2>/dev/null)" \
		|| ! parse_gate_definitions "$defs"; then
		approve_refuse "作業ツリーの scanner から承認の鍵を取れない"
		return 1
	fi
	out="$(git config --local --get-all "$GATE_KEY" 2>/dev/null)"
	rc=$?
	if [ "$rc" -eq 1 ]; then
		printf '承認の記録は無い\n'
		return 0
	fi
	[ "$rc" -eq 0 ] || { approve_refuse "承認の記録を読めない（git config rc=$rc）"; return 1; }
	if [ "$mode" = list ]; then printf '%s\n' "$out"; return 0; fi
	git config --local --unset-all "$GATE_KEY" || return 1
	printf '承認の記録を全て消した\n'
}

approve_main() {
	local mode=approve tip_arg="" npos=0 arg top
	trap 'rm -f "$SCANNER_TMP" "$RECORDS_TMP"' EXIT
	for arg in "$@"; do
		case "$arg" in
			-h | --help) approve_usage; return 0 ;;
			--show | --list | --clear)
				[ "$mode" = approve ] || { approve_usage >&2; return 2; }
				mode="${arg#--}" ;;
			-*) approve_usage >&2; return 2 ;;
			*) tip_arg="$arg"; npos=$((npos + 1)) ;;
		esac
	done
	case "$mode" in
		approve | show) [ "$npos" -eq 1 ] || { approve_usage >&2; return 2; } ;;
		*) [ "$npos" -eq 0 ] || { approve_usage >&2; return 2; } ;;
	esac
	top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
	[ -n "$top" ] || { approve_refuse "git の作業ツリーの中で走らせてください"; return 1; }
	cd "$top" || return 1
	case "$mode" in
		list | clear) run_records "$mode" ;;
		*) run_approval "$mode" "$tip_arg" ;;
	esac
}

# Sourcing this file (the tests do) defines the functions and runs nothing.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then approve_main "$@"; fi
