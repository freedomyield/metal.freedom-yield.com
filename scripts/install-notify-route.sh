#!/usr/bin/env bash
# install-notify-route.sh — validator-host installer (root) for the single notify route.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe. No network, no broadcast, no AI call.
#
# One mode per call (spec docs/superpowers/specs/2026-11-30-notify-single-route-design.md 5.2, 9.2):
#   --install-secrets    read the token (line 1) and the URL (line 2) from stdin; write them into the
#                        conf dir (dir 750, files 640, owner 0, group = group of the repo checkout)
#   --install-spool      make the spool dir (setgid 2770, owner 0, group = group of the checkout)
#   --install-flush-cron write /etc/cron.d/<flush cron file> (user = owner of the checkout; env head
#                        FY_LIVE=1; linted by check-cron-file.sh before it is written)
#   --strip-old-env      remove the FYD_NOTIFY= and NTFY_TOPIC_FILE= lines (and nothing else) from the
#                        metal-* and freedom-yield-* cron files
#   --remove-topic-file  remove the old topic file (the only place that names it)
#   --dry-run            with any mode: report only, change nothing
#
# Where to connect: run by hand on the validator host, one mode at a time (spec 9.2, steps 3 / 4 / 5).
# How to remove: delete this file with the route (spec 8); nothing else reads it.
#
# Env overrides (test time; each also waives the root requirement of the mode it moves):
#   FYD_NOTIFY_CONF_DIR   conf dir (default: the validator-host place of notify-config.sh)
#   FYD_NOTIFY_SPOOL_DIR  spool dir (same)
#   FYD_CRON_DIR          cron dir (default /etc/cron.d)         — --install-flush-cron, --strip-old-env
#   FYD_BACKUP_DIR        where changed cron files are copied (default /var/backups/metal-notify-route-<stamp>)
#   FYD_OLD_TOPIC_FILE    the old topic file                     — --remove-topic-file
#   FYD_REPO_PATH         the repo checkout (default: the checkout this script is in)
#   FYD_CRON_USER         the cron account (default: the owner of the checkout; root stops the installer)
#
# Exit codes: 0 ok / 1 usage / 2 not root /
#   3 post-edit or chown check failed (everything this run did is undone) /
#   4 token or URL malformed (nothing written) /
#   5 checkout group unusable (missing, unreadable or root; nothing written) /
#   6 the flush cron file failed the check-cron-file.sh pre-flight (or the checker is missing) /
#   7 notify-flush.sh is missing from the checkout /
#   8 the spool path exists and is not a plain directory /
#   9 the cron account cannot be named, or is not in the group of the checkout

set -euo pipefail

# --- definition table (values only this installer needs; the route's own names live in lib/notify-config.sh)
ROUTE_CRON_DIR_DEFAULT='/etc/cron.d'
ROUTE_CRON_FILE_GLOBS='metal-* freedom-yield-*'
ROUTE_OLD_ENV_NAMES='FYD_NOTIFY NTFY_TOPIC_FILE'
ROUTE_BACKUP_DIR_PREFIX='/var/backups/metal-notify-route-'
ROUTE_OLD_TOPIC_FILE_DEFAULT='/etc/freedom-yield/ntfy-topic'
ROUTE_FLUSH_SCRIPT_REL='scripts/notify-flush.sh'
ROUTE_CRON_CHECKER_REL='scripts/check-cron-file.sh'
ROUTE_CRON_PATH_VALUE='/usr/local/bin:/usr/bin:/bin'
ROUTE_CRON_FILE_MODE='644'
ROUTE_OWNER_UID='0'
ROUTE_GROUP_ID_PATTERN='^[1-9][0-9]*$'
ROUTE_TMP_NAME='install-notify-route.XXXXXX'

ROUTE_SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=SCRIPTDIR/lib/notify-config.sh
. "${ROUTE_SCRIPT_DIR}/lib/notify-config.sh"
# shellcheck source=SCRIPTDIR/lib/cron-filename-guard.sh
. "${ROUTE_SCRIPT_DIR}/lib/cron-filename-guard.sh"
# shellcheck source=SCRIPTDIR/lib/host-account.sh
. "${ROUTE_SCRIPT_DIR}/lib/host-account.sh"

ROUTE_REPO="${FYD_REPO_PATH:-$(dirname "$ROUTE_SCRIPT_DIR")}"
ROUTE_OLD_ENV_PATTERN="^[[:space:]]*(${ROUTE_OLD_ENV_NAMES// /|})[[:space:]]*="
ROUTE_DRY_RUN=0
ROUTE_MODE=''
ROUTE_MODE_COUNT=0
ROUTE_GROUP_ID=''
ROUTE_TMP_PATH=''
ROUTE_BACKUP_DIR=''
ROUTE_TOKEN_VALUE=''
ROUTE_URL_VALUE=''
ROUTE_COUNT_CHANGED=0
ROUTE_COUNT_OK=0
ROUTE_COUNT_SKIPPED=0

route_install_usage() { sed -n '2,36p' "$0" | sed 's/^# \?//'; }
route_install_fail() { echo "ERROR: $2" >&2; exit "$1"; }
route_install_cleanup() { if [ -n "$ROUTE_TMP_PATH" ]; then rm -f "${ROUTE_TMP_PATH:?}"; fi; }
trap route_install_cleanup EXIT

route_install_set_mode() {
	ROUTE_MODE="$1"
	ROUTE_MODE_COUNT=$((ROUTE_MODE_COUNT + 1))
}

route_install_parse_args() {
	local arg
	for arg in "$@"; do
		case "$arg" in
			--dry-run) ROUTE_DRY_RUN=1 ;;
			--install-secrets|--install-spool|--install-flush-cron|--strip-old-env|--remove-topic-file)
				route_install_set_mode "${arg#--}" ;;
			-h|--help) route_install_usage; exit 0 ;;
			*) route_install_fail 1 "unknown arg: $arg" ;;
		esac
	done
	[ "$ROUTE_MODE_COUNT" -eq 1 ] || route_install_fail 1 "give exactly one mode (see --help)"
}

# route_install_require_root_unless_set <value> <label> — an empty value means the real default place.
route_install_require_root_unless_set() {
	if [ -z "$1" ] && [ "$(id -u)" -ne 0 ]; then
		route_install_fail 2 "must run as root to touch $2 (usage: sudo bash $0)"
	fi
}

# route_install_mode_of <path> — octal permission bits incl. setgid (GNU stat first, then BSD, whose %Lp drops setgid).
route_install_mode_of() {
	local bsd_mode
	stat -c '%a' "$1" 2>/dev/null && return 0
	bsd_mode="$(stat -f '%p' "$1")" || return 1
	printf '%o\n' $(( 8#$bsd_mode & 8#7777 ))
}

# route_install_load_group — sets ROUTE_GROUP_ID to the numeric group of the checkout, or stops (exit 5)
# when it is missing, unreadable, malformed or root. Safe side: no group, no install.
route_install_load_group() {
	local gid
	gid="$(stat -c '%g' -- "$ROUTE_REPO" 2>/dev/null || stat -f '%g' -- "$ROUTE_REPO" 2>/dev/null || true)"
	[[ "$gid" =~ $ROUTE_GROUP_ID_PATTERN ]] || route_install_fail 5 "checkout group unusable"
	ROUTE_GROUP_ID="$gid"
}

# route_install_user_in_group <user> — 0 only when id lists the checkout group for that user.
route_install_user_in_group() {
	local gids g
	gids="$(id -G -- "$1" 2>/dev/null)" || return 1
	for g in $gids; do
		if [ "$g" = "$ROUTE_GROUP_ID" ]; then return 0; fi
	done
	return 1
}

route_install_conf_dir() { printf '%s' "${FYD_NOTIFY_CONF_DIR:-$FYD_NOTIFY_CONF_DIR_DEFAULT}"; }
route_install_spool_dir() { printf '%s' "${FYD_NOTIFY_SPOOL_DIR:-$FYD_NOTIFY_SPOOL_DIR_DEFAULT}"; }
route_install_cron_dir() { printf '%s' "${FYD_CRON_DIR:-$ROUTE_CRON_DIR_DEFAULT}"; }

# ---------------------------------------------------------------- secrets

ROUTE_CONF_DIR_CREATED=0

# route_install_undo_secrets — remove what this run created (temp file, and a new dir with its files).
route_install_undo_secrets() {
	local dir
	route_install_cleanup
	ROUTE_TMP_PATH=''
	if [ "$ROUTE_CONF_DIR_CREATED" -eq 1 ]; then
		dir="$(route_install_conf_dir)"
		rm -f "${dir:?}/${FYD_NOTIFY_TOKEN_FILE_NAME:?}" "${dir:?}/${FYD_NOTIFY_URL_FILE_NAME:?}"
		rmdir "$dir" 2>/dev/null || true
	fi
}

# route_install_give_group <path> — owner 0, group = checkout group; exit 3 (undo) on failure.
route_install_give_group() {
	if ! chown "${ROUTE_OWNER_UID}:${ROUTE_GROUP_ID}" "$1" 2>/dev/null; then
		route_install_undo_secrets
		route_install_fail 3 "chown failed — nothing left behind"
	fi
}

# route_install_read_stdin — sets ROUTE_TOKEN_VALUE and ROUTE_URL_VALUE or exits 4 (nothing written).
route_install_read_stdin() {
	local extra=''
	IFS= read -r ROUTE_TOKEN_VALUE || true
	IFS= read -r ROUTE_URL_VALUE || true
	if IFS= read -r extra; then
		route_install_fail 4 "stdin has more than 2 lines"
	fi
	[ -z "$extra" ] || route_install_fail 4 "stdin has more than 2 lines"
	[[ "$ROUTE_TOKEN_VALUE" =~ $FYD_NOTIFY_TOKEN_PATTERN ]] || route_install_fail 4 "line 1 is not a valid token"
	[[ "$ROUTE_URL_VALUE" =~ $FYD_NOTIFY_URL_PATTERN ]] || route_install_fail 4 "line 2 is not a valid URL"
}

# route_install_place_secret <dir> <name> <value> — umask 077 temp file, then mv into place.
route_install_place_secret() {
	local dir="$1" name="$2" value="$3"
	ROUTE_TMP_PATH="$(umask 077; mktemp "${dir}/.install.XXXXXX")"
	printf '%s\n' "$value" > "$ROUTE_TMP_PATH"
	route_install_give_group "$ROUTE_TMP_PATH"
	chmod "$FYD_NOTIFY_CONF_FILE_MODE" "$ROUTE_TMP_PATH"
	mv "$ROUTE_TMP_PATH" "${dir}/${name}"
	ROUTE_TMP_PATH=''
	echo "installed: ${name} ($(route_install_mode_of "${dir}/${name}"))"
}

route_install_run_install_secrets() {
	local dir
	route_install_require_root_unless_set "${FYD_NOTIFY_CONF_DIR:-}" "the secret directory"
	route_install_read_stdin
	route_install_load_group
	dir="$(route_install_conf_dir)"
	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then
		echo "would install: ${FYD_NOTIFY_TOKEN_FILE_NAME} (${FYD_NOTIFY_CONF_FILE_MODE})"
		echo "would install: ${FYD_NOTIFY_URL_FILE_NAME} (${FYD_NOTIFY_CONF_FILE_MODE})"
		return 0
	fi
	if [ ! -d "$dir" ]; then ROUTE_CONF_DIR_CREATED=1; fi
	mkdir -p "$dir"
	route_install_give_group "$dir"
	chmod "$FYD_NOTIFY_CONF_DIR_MODE" "$dir"
	route_install_place_secret "$dir" "$FYD_NOTIFY_TOKEN_FILE_NAME" "$ROUTE_TOKEN_VALUE"
	route_install_place_secret "$dir" "$FYD_NOTIFY_URL_FILE_NAME" "$ROUTE_URL_VALUE"
}

# ------------------------------------------------------------------ spool

route_install_run_install_spool() {
	local dir created=0
	route_install_require_root_unless_set "${FYD_NOTIFY_SPOOL_DIR:-}" "the spool directory"
	route_install_load_group
	dir="$(route_install_spool_dir)"
	if [ -L "$dir" ] || { [ -e "$dir" ] && [ ! -d "$dir" ]; }; then
		route_install_fail 8 "the spool path exists and is not a plain directory"
	fi
	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then
		echo "would install: spool dir (${FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST})"
		return 0
	fi
	if [ ! -d "$dir" ]; then created=1; fi
	mkdir -p "$dir"
	if ! chown "${ROUTE_OWNER_UID}:${ROUTE_GROUP_ID}" "$dir" 2>/dev/null; then
		if [ "$created" -eq 1 ]; then rmdir "$dir" 2>/dev/null || true; fi
		route_install_fail 3 "chown failed — nothing left behind"
	fi
	chmod "$FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST" "$dir"
	echo "installed: spool dir ($(route_install_mode_of "$dir"))"
}

# ------------------------------------------------------------------- cron

route_install_backup_file() {
	mkdir -p "$ROUTE_BACKUP_DIR"
	cp -p "$1" "${ROUTE_BACKUP_DIR}/$(basename "$1")"
}

route_install_prepare_backup_dir() {
	if [ -n "${FYD_BACKUP_DIR:-}" ]; then
		ROUTE_BACKUP_DIR="$FYD_BACKUP_DIR"
	else
		ROUTE_BACKUP_DIR="${ROUTE_BACKUP_DIR_PREFIX}$(date -u +%Y%m%d-%H%M%S)"
	fi
}

# route_install_replace_file <file> <new content path> — keep the mode (644 where it cannot be copied).
route_install_replace_file() {
	chmod "$(route_install_mode_of "$1")" "$2" 2>/dev/null || chmod "$ROUTE_CRON_FILE_MODE" "$2"
	chown --reference="$1" "$2" 2>/dev/null || true
	mv "$2" "$1"
}

# route_install_restore_and_fail <file> — put the saved copy back, exit 3.
route_install_restore_and_fail() {
	cp -p "${ROUTE_BACKUP_DIR}/$(basename "$1")" "$1"
	route_install_fail 3 "post-edit check failed for $(basename "$1") — restored"
}

# route_install_flush_cron_content — the cron file text (stdout). Same shape as install-metal-host-drift-cron.sh.
route_install_flush_cron_content() {
	local cron_user="$1"
	cat <<CRON
# Resend the notices that did not reach the notify put (the spool). One run takes at most
# ${FYD_NOTIFY_CRON_FLUSH_MAX} items, oldest first, and stops at the first answer that is not ${FYD_NOTIFY_SUCCESS_HTTP_CODE}.
# Managed by scripts/install-notify-route.sh — edit there, not here.
SHELL=/bin/bash
PATH=${ROUTE_CRON_PATH_VALUE}
FY_LIVE=1
${FYD_NOTIFY_FLUSH_CRON_SCHEDULE} ${cron_user} bash ${ROUTE_REPO}/${ROUTE_FLUSH_SCRIPT_REL} 2>&1 | logger -t ${FYD_NOTIFY_FLUSH_CRON_FILE}
CRON
}

# route_install_lint_flush_cron <path> — the repo's linter must exist and pass; anything else stops (exit 6).
route_install_lint_flush_cron() {
	local checker="${ROUTE_REPO}/${ROUTE_CRON_CHECKER_REL}"
	[ -x "$checker" ] || route_install_fail 6 "cron checker missing or not executable: ${ROUTE_CRON_CHECKER_REL}"
	if ! bash "$checker" "$1"; then
		route_install_fail 6 "proposed cron file failed ${ROUTE_CRON_CHECKER_REL} — not installing"
	fi
}

route_install_run_install_flush_cron() {
	local cron_dir target cron_user
	route_install_require_root_unless_set "${FYD_CRON_DIR:-}" "$ROUTE_CRON_DIR_DEFAULT"
	route_install_load_group
	[ -f "${ROUTE_REPO}/${ROUTE_FLUSH_SCRIPT_REL}" ] || route_install_fail 7 "${ROUTE_FLUSH_SCRIPT_REL} missing from the checkout"
	cron_user="$(fyd_cron_user "$ROUTE_REPO")" || route_install_fail 9 "cannot name the cron account (owner of the checkout is root or unknown)"
	route_install_user_in_group "$cron_user" || route_install_fail 9 "the cron account is not in the group of the checkout"
	cron_dir="$(route_install_cron_dir)"
	target="${cron_dir}/${FYD_NOTIFY_FLUSH_CRON_FILE}"
	ROUTE_TMP_PATH="$(mktemp "${TMPDIR:-/tmp}/${ROUTE_TMP_NAME}")"
	route_install_flush_cron_content "$cron_user" > "$ROUTE_TMP_PATH"
	route_install_lint_flush_cron "$ROUTE_TMP_PATH"
	if [ -f "$target" ] && cmp -s "$target" "$ROUTE_TMP_PATH"; then
		echo "ok: ${FYD_NOTIFY_FLUSH_CRON_FILE} already up to date (no change)"
		return 0
	fi
	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then
		echo "would install: ${FYD_NOTIFY_FLUSH_CRON_FILE} (${FYD_NOTIFY_FLUSH_CRON_SCHEDULE})"
		return 0
	fi
	route_install_prepare_backup_dir
	if [ -f "$target" ]; then
		route_install_backup_file "$target"
		echo "backed up: ${FYD_NOTIFY_FLUSH_CRON_FILE} to ${ROUTE_BACKUP_DIR}/"
	fi
	if [ -z "${FYD_CRON_DIR:-}" ]; then
		install -m "$ROUTE_CRON_FILE_MODE" -o root -g root "$ROUTE_TMP_PATH" "$target"
	else
		install -m "$ROUTE_CRON_FILE_MODE" "$ROUTE_TMP_PATH" "$target"
	fi
	echo "installed: ${FYD_NOTIFY_FLUSH_CRON_FILE} (${FYD_NOTIFY_FLUSH_CRON_SCHEDULE})"
}

# route_install_strip_old_lines <file> <out> — copy without the two old env lines; every other byte kept
# (a last line with no newline stays without one).
route_install_strip_old_lines() {
	local line has_newline
	while :; do
		if IFS= read -r line; then has_newline=1; else [ -n "$line" ] || break; has_newline=0; fi
		if ! printf '%s\n' "$line" | grep -qE "$ROUTE_OLD_ENV_PATTERN"; then
			if [ "$has_newline" -eq 1 ]; then printf '%s\n' "$line"; else printf '%s' "$line"; fi
		fi
	done < "$1" > "$2"
}

route_install_strip_one() {
	local f="$1" bn removed
	bn="$(basename "$f")"
	removed="$(grep -cE "$ROUTE_OLD_ENV_PATTERN" "$f" || true)"
	if [ "$removed" -eq 0 ]; then
		ROUTE_COUNT_OK=$((ROUTE_COUNT_OK + 1)); echo "ok:      ${bn} (no old env line)"; return 0
	fi
	ROUTE_COUNT_CHANGED=$((ROUTE_COUNT_CHANGED + 1))
	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then echo "would strip: ${bn} (${removed} line(s))"; return 0; fi
	route_install_backup_file "$f"
	ROUTE_TMP_PATH="$(mktemp "${TMPDIR:-/tmp}/${ROUTE_TMP_NAME}")"
	route_install_strip_old_lines "$f" "$ROUTE_TMP_PATH"
	route_install_replace_file "$f" "$ROUTE_TMP_PATH"
	ROUTE_TMP_PATH=''
	if grep -qE "$ROUTE_OLD_ENV_PATTERN" "$f"; then route_install_restore_and_fail "$f"; fi
	echo "stripped: ${bn} (${removed} line(s))"
}

route_install_print_strip_summary() {
	local prefix='summary:' label='stripped'
	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then prefix='DRY-RUN summary:'; label='would be stripped'; fi
	echo "${prefix} ${label} ${ROUTE_COUNT_CHANGED}, ok ${ROUTE_COUNT_OK}, skipped (not cron-executed) ${ROUTE_COUNT_SKIPPED}"
	if [ "$ROUTE_DRY_RUN" -eq 0 ] && [ "$ROUTE_COUNT_CHANGED" -gt 0 ]; then echo "backups: ${ROUTE_BACKUP_DIR}/"; fi
}

route_install_run_strip_old_env() {
	local cron_dir glob f bn
	route_install_require_root_unless_set "${FYD_CRON_DIR:-}" "$ROUTE_CRON_DIR_DEFAULT"
	cron_dir="$(route_install_cron_dir)"
	route_install_prepare_backup_dir
	for glob in $ROUTE_CRON_FILE_GLOBS; do
		for f in "$cron_dir"/$glob; do
			[ -f "$f" ] || continue
			bn="$(basename "$f")"
			if ! is_cron_executed_filename "$bn"; then
				ROUTE_COUNT_SKIPPED=$((ROUTE_COUNT_SKIPPED + 1))
				echo "skipped (not a cron-executed filename): ${bn}"
				continue
			fi
			route_install_strip_one "$f"
		done
	done
	echo ""
	route_install_print_strip_summary
}

# ------------------------------------------------------------- topic file

route_install_run_remove_topic_file() {
	local path="${FYD_OLD_TOPIC_FILE:-$ROUTE_OLD_TOPIC_FILE_DEFAULT}"
	route_install_require_root_unless_set "${FYD_OLD_TOPIC_FILE:-}" "the old topic file"
	if [ ! -e "$path" ] && [ ! -L "$path" ]; then echo "absent: old topic file"; return 0; fi
	if [ "$ROUTE_DRY_RUN" -eq 1 ]; then echo "would remove: old topic file"; return 0; fi
	rm -f -- "$path"
	echo "removed: old topic file"
}

route_install_main() {
	route_install_parse_args "$@"
	case "$ROUTE_MODE" in
		install-secrets) route_install_run_install_secrets ;;
		install-spool) route_install_run_install_spool ;;
		install-flush-cron) route_install_run_install_flush_cron ;;
		strip-old-env) route_install_run_strip_old_env ;;
		remove-topic-file) route_install_run_remove_topic_file ;;
	esac
}

route_install_main "$@"
