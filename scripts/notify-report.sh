#!/usr/bin/env bash
# scripts/notify-report.sh — one screen about the notify spool and the journal (read only; writes nothing, sends nothing).
# CHAIN: none — reads the spool dir and the journal.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe.
#
# Usage: scripts/notify-report.sh [--since <value passed to journalctl --since>]   (default: today)
# Shows: waiting items, the oldest one's time (JST), the last_failure word counts, the dropped count, how many files sit in
#   rejected/ and corrupt/, and the journal's "metal-notify" lines counted per action and word (no journalctl: "journal: 無し").
# Exit: 0 / 1 the spool dir is not usable (the journal part is still shown) / 64 bad arguments.
#
# Where to connect: run it by hand on the host (W7 checks, or when the operator looks at a host). How to remove: delete this file.

set -u

REPORT_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/lib/notify-spool.sh
. "$REPORT_SCRIPT_DIR/lib/notify-spool.sh"

# --- definition table of this script (the shared names live in notify-config.sh)
REPORT_SINCE_DEFAULT='today'
REPORT_JOURNAL_TOOL='journalctl'
REPORT_UNREADABLE_WORD='unreadable'

# report_failure_counts — "<count> <word>" lines (most first) over the last_failure of every waiting item.
report_failure_counts() {
	local path word
	while IFS= read -r path <&3; do
		word="$(notify_spool_item_field "$path" last_failure)"
		[[ "$word" =~ $NOTIFY_SPOOL_WORD_PATTERN ]] || word="$REPORT_UNREADABLE_WORD"
		printf '%s\n' "$word"
	done 3< <(notify_spool_list) | LC_ALL=C sort | uniq -c | LC_ALL=C sort -rn
}

# report_journal <since> — the journal lines of the tag counted per "<action> <word>", and per action.
report_journal() {
	local text
	if ! command -v "$REPORT_JOURNAL_TOOL" >/dev/null 2>&1; then
		echo "journal: 無し"
		return 0
	fi
	if ! text="$("$REPORT_JOURNAL_TOOL" -t "$FYD_NOTIFY_LOG_TAG" --since "$1" -o cat -q --no-pager 2>/dev/null)"; then
		echo "journal: 読めない（journalctl が失敗。読める user で実行する）"
		return 0
	fi
	echo "journal ($1):"
	printf '%s\n' "$text" | awk -v tag="$FYD_NOTIFY_LOG_TAG:" '
		$1 == tag && $2 != "" { word = ($3 == "" ? "-" : $3); kinds[$2 " " word]++; total[$2]++ }
		END {
			n = 0
			for (k in kinds) { printf "  %s: %d\n", k, kinds[k]; n++ }
			if (n == 0) print "  (行なし)"
			for (a in total) printf "  動き合計 %s: %d\n", a, total[a]
		}' | LC_ALL=C sort
}

# report_spool — the spool part; rc 1 when the dir is not usable.
report_spool() {
	local oldest
	if ! notify_spool_is_usable; then
		echo "溜めの dir: 使えない（無い・リンク・書けない）"
		return 1
	fi
	echo "溜めの件数: $(notify_spool_count)"
	oldest="$(notify_spool_oldest_epoch)"
	if [ -n "$oldest" ]; then echo "最も古い時刻: $(notify_text_format_or_unknown "$oldest") JST"; else echo "最も古い時刻: 無し"; fi
	echo "last_failure の語ごとの数:"
	report_failure_counts | sed -e 's/^ */  /'
	echo "捨てた数 (dropped_count): $(notify_spool_dropped_count)"
	echo "rejected/: $(notify_spool_count_dir "$NOTIFY_SPOOL_REJECTED_DIR_NAME")"
	echo "corrupt/: $(notify_spool_count_dir "$NOTIFY_SPOOL_CORRUPT_DIR_NAME")"
	return 0
}

since="$REPORT_SINCE_DEFAULT"
case "$#" in
	0) ;;
	2)
		if [ "$1" != "--since" ]; then echo "usage: notify-report.sh [--since <value>]" >&2; exit 64; fi
		since="$2"
		;;
	*) echo "usage: notify-report.sh [--since <value>]" >&2; exit 64 ;;
esac

rc=0
report_spool || rc=1
report_journal "$since"
exit "$rc"
