#!/usr/bin/env bash
# install-web-host-external-watch.sh — place the off-host validator watchdog
# ("外部見張り", scripts/external-watch.sh) and the single notify route's sender on
# the web host, and arm both in the site account's crontab.
#
# CHAIN: none. PRIME_DIRECTIVE: safe (no broadcast-capable command).
# BROADCASTS NOTHING.
#
# Motivation (2026-09-24 incident): every monitor living on the validator
# host is blind to that host losing connectivity — a ~100 h outage delivered
# no alert. The watchdog therefore runs on a different machine, the web host,
# as the site account, every 5 minutes. This installer is the only supported
# way to put it there. Its notices go through the one notify route (spec
# docs/superpowers/specs/2026-11-30-notify-single-route-design.md 5.2, 9.4):
# fyd_notify -> one put to ops; what cannot be sent waits in a spool and a
# second cron line sends it again.
#
# What it changes on the web host (and nothing else):
#   ~WATCH_ACCOUNT/metal-fy-watch/            dir 700, owner WATCH_ACCOUNT
#     bin/external-watch.sh  bin/notify-flush.sh                                700
#     bin/lib/side-effects.sh  bin/lib/notify-{config,text,put,spool,send}.sh   600 (bin/lib 700)
#     etc/watch.env                                                             600
#     etc/notify-relay/{token,url}   only with --relay-secrets (dir 750, files 640, owner root)
#     state/notify-spool/   dir 700 (waiting notices)
#     state/ log/ backup/                                                       700
#   WATCH_ACCOUNT's crontab, strictly between the lines
#     # BEGIN metal-fy-external-watch
#     # END metal-fy-external-watch
#   The block is exactly 2 lines: the watch (every 5 minutes) and the flush
#   (the definition table's schedule), both with FY_LIVE=1 and the two place
#   env FYD_NOTIFY_CONF_DIR / FYD_NOTIFY_SPOOL_DIR pointing into metal-fy-watch/.
#   Every crontab line outside those markers is verified identical before
#   and after the write (co-tenant projects share this crontab); on any
#   mismatch the backed-up crontab is restored and the installer fails.
#   Does not touch other projects, /etc, system cron, users, services,
#   firewall or web server configuration. No sudo, no useradd.
#
# The validator host is NEVER contacted by this installer (no ssh, no key,
# no command). VALIDATOR_HOST is only written into watch.env for the watch's
# own TCP reachability probe.
#
# Secrets handling:
#   - The route's token and URL (the sender's own credentials) are placed only by
#     --relay-secrets; they travel on the remote session's stdin and are never
#     printed, never in argv. The watch has no other credential and no other place to send to.
#   - The validator host address is delivered on the remote session's stdin,
#     not in argv, and is never printed: output shows `<validator host>`.
#     Web host address and key path are masked the same way.
#   - Every file under metal-fy-watch/ is written AS the site account (the
#     root session only reads account data through that account), so a
#     planted symlink there can never make root write elsewhere.
#
# Steps (install):
#   1. ssh pre-check of the web host (BatchMode; no password prompts).
#   2. detect VALIDATOR_JSON from the push wrapper's `__fy_root='<dir>'`
#      line (~WATCH_ACCOUNT/bin/receive-metal-push), or FY_WEB_API_DIR.
#   3. install bin/ (the 8 files of the route) + etc/watch.env + the spool dir
#      (existing files backed up to backup/).
#   4. self-test: run the watch once WITHOUT FY_LIVE as the account (with the two
#      place env, like cron) and print its log line. A non-zero exit stops here,
#      BEFORE the crontab is armed, so a watch that cannot even read its config
#      or load its libs never goes to cron.
#   5. crontab block (backup to backup/crontab.bak-<ts>, write, verify,
#      restore on failure).
#
# --relay-secrets: place the token and URL (a separate step, after the install).
#
# --uninstall: remove the crontab block (same verification, crontab backed up
# to ~WATCH_ACCOUNT/metal-fy-watch-crontab.bak-<ts> first; only the newest 3
# files of exactly that name are kept, nothing else is touched), then remove
# ~WATCH_ACCOUNT/metal-fy-watch/ (including the route's token and URL and any
# notices still waiting in the spool).
# Needs only the WEB_HOST_* variables and WATCH_ACCOUNT.
#
# Usage (operator, from the Mac):
#   WEB_HOST=<addr> WEB_HOST_KEY=<key> WATCH_ACCOUNT=<web host account> VALIDATOR_HOST=<addr> \
#     bash scripts/install-web-host-external-watch.sh [--dry-run]
#   WEB_HOST=<addr> WEB_HOST_KEY=<key> WATCH_ACCOUNT=<web host account> RELAY_TOKEN_FILE=<file> RELAY_URL_FILE=<file> \
#     bash scripts/install-web-host-external-watch.sh --relay-secrets [--dry-run]
#   WEB_HOST=<addr> WEB_HOST_KEY=<key> WATCH_ACCOUNT=<web host account> \
#     bash scripts/install-web-host-external-watch.sh --uninstall [--dry-run]
#
# Options:
#   --dry-run        Connect + inspect + print what would change. Writes nothing.
#   --print-remote   Print the remote script and exit. No SSH, no env needed,
#                    no host values embedded (they travel on stdin at run time).
#   --uninstall      Remove the crontab block and ~WATCH_ACCOUNT/metal-fy-watch.
#   --relay-secrets  place the route's token and URL in ~WATCH_ACCOUNT/metal-fy-watch/etc/notify-relay/
#                    (dir 750, files 640; the SITE account writes them, root only hands over
#                    ownership: owner root, group = the group of the watch dir, done on open file
#                    descriptors, opened with O_NOFOLLOW|O_NONBLOCK by perl — needed on the web
#                    host — after checking the opened objects). A watch dir in group 0 is refused.
#                    Needs RELAY_TOKEN_FILE and RELAY_URL_FILE (Mac paths of the two files; the
#                    values travel on stdin only and are never printed). Add --dry-run to check
#                    without writing.
#
# Env (none is ever echoed):
#   WEB_HOST             required
#   WEB_HOST_USER        default root (crontab -u needs it)
#   WEB_HOST_KEY         required, no default
#   WATCH_ACCOUNT        required, no default (WATCH_ACCOUNT=<web host account>)
#   VALIDATOR_HOST       required for install (written to watch.env only;
#                        never contacted)
#   RELAY_TOKEN_FILE     --relay-secrets only: Mac file holding the token (one line)
#   RELAY_URL_FILE       --relay-secrets only: Mac file holding the put URL (one line)
#   FY_WEB_API_DIR       web host api/ dir holding validator.json; skips
#                        auto-detection from the push wrapper
#   WATCH_PUBLIC_STATUS  public status file for the phone status page
#                        (/api/watch-status.json, docs/MONITORING_OPS.md §14.7):
#                          auto  = watch-status.json in the same api/ dir as
#                                  validator.json (the site's served api/)
#                          off   = disable (removes the key)
#                          /abs/path.json = explicit target
#                          unset = keep what the installed watch.env has
#                                  (disabled on a first install)
#
# Test mode: SKIP_SSH=1 runs both remote halves locally with `bash -c` (no
# host contacted). Only then are these honoured: SKIP_SSH_HOME (fake account
# home), SKIP_SSH_SELFTEST_PATH (PATH for the self-test, e.g. with stubs),
# SKIP_SSH_WATCH_SRC (substitute watch script). Tests put a fake `crontab`
# on PATH.
#
# Exit codes:
#   0  installed / already up to date / uninstalled / dry-run / print done
#   2  local precondition failed (env, key unreadable, bad arg, bad source)
#   3  ssh pre-check failed
#   4  account, its home, or runuser not usable on the web host (--relay-secrets: token/URL malformed)
#   5  a symlink under the watch dir, or the spool path is not a plain dir
#      (--relay-secrets: no watch dir yet, or its group is root's)
#   6  VALIDATOR_JSON dir undeterminable (pass FY_WEB_API_DIR) or invalid
#   7  crontab verification failed — original crontab RESTORED
#   8  watch self-test failed (crontab not armed)
#   9  crontab unreadable or its markers malformed — nothing written
#   10 CRITICAL: crontab restore could not be verified (backup path printed)
#   11 installed layout failed mode/owner verification
#      (--relay-secrets: a placed entry failed the open-descriptor check or the final owner/mode check)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# --- definition table (Mac side). The remote half checks every name it is sent against its own shape.
# The files placed under metal-fy-watch/bin/ (spec 5.2), in the order their bodies travel on stdin:
ROUTE_FILES='external-watch.sh notify-flush.sh lib/side-effects.sh lib/notify-config.sh lib/notify-text.sh lib/notify-put.sh lib/notify-spool.sh lib/notify-send.sh'
ROUTE_CONFIG_REL='lib/notify-config.sh'

MODE=install
DRY_RUN=0
PRINT_REMOTE=0
SECRETS_ONLY=0
for arg in "$@"; do
	case "$arg" in
		--dry-run)      DRY_RUN=1 ;;
		--print-remote) PRINT_REMOTE=1 ;;
		--uninstall)    MODE=uninstall ;;
		--relay-secrets) SECRETS_ONLY=1 ;;
		-h|--help)      sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*)              echo "ERROR (2): unknown arg: $arg" >&2; exit 2 ;;
	esac
done
if [ "$SECRETS_ONLY" = 1 ]; then
	if [ "$MODE" != install ]; then
		echo "ERROR (2): --relay-secrets cannot be combined with --uninstall" >&2; exit 2
	fi
	MODE=relay-secrets
fi

# The remote half. Runs as WEB_HOST_USER (root) on the web host via
# `bash -c <script> _ <args>`; data (validator host, file contents) arrives on
# stdin, never in argv. Kept in one place so --print-remote shows exactly what runs.
read -r -d '' REMOTE_SCRIPT <<'REMOTE_EOF' || true
# shellcheck disable=SC2016  # child-bash "$1".. and the cron line's literal $HOME are intended
set -euo pipefail
cd /

MODE="${1:?internal: mode arg missing}"
DRY_RUN="${2:-0}"
ACCT="${3:?internal: account arg missing}"
API_DIR_OVERRIDE="${4:-}"
# $5/$6 exist only for the SKIP_SSH=1 test mode (fake home, stubbed PATH for
# the self-test). POSITIONAL rather than environment, so nothing in the remote
# environment can redirect them; a real run always passes them empty.
HOME_OVERRIDE="${5:-}"
SELFTEST_PATH="${6:-}"
# $7: WATCH_PUBLIC_STATUS request ("" keep | auto | off | /abs/path.json).
PUBSTAT_REQ="${7:-}"
# $8: the files to place under bin/ (install): space-separated, each shape-checked below.
ROUTE_FILES="${8:-}"
[ -n "$SELFTEST_PATH" ] || SELFTEST_PATH=/usr/bin:/bin

# --- definition table (web host side). The route's own names and values (modes, schedule, file names,
# token and URL patterns) are read from the received lib/notify-config.sh, never repeated here.
BEGIN_MARK='# BEGIN metal-fy-external-watch'
END_MARK='# END metal-fy-external-watch'
WATCH_DIR_NAME='metal-fy-watch'
CONF_REL='etc/notify-relay'
SPOOL_REL='state/notify-spool'
CONFIG_REL='lib/notify-config.sh'
ROUTE_FILE_SHAPE_RE='^(external-watch|notify-flush)[.]sh$|^lib/[a-z][a-z-]*[.]sh$'
# The cron lines keep a literal $HOME (cron expands it); the pieces below are plain strings, expanded once here.
CRON_WATCH_HOME='$HOME/'"$WATCH_DIR_NAME"
CRON_ENV="FY_LIVE=1 FYD_NOTIFY_CONF_DIR=${CRON_WATCH_HOME}/${CONF_REL} FYD_NOTIFY_SPOOL_DIR=${CRON_WATCH_HOME}/${SPOOL_REL}"
CRON_LOG_REDIRECT=">>${CRON_WATCH_HOME}/log/cron.err 2>&1"
WATCH_CRON_LINE="*/5 * * * * ${CRON_ENV} /bin/bash ${CRON_WATCH_HOME}/bin/external-watch.sh ${CRON_LOG_REDIRECT}"
TS="$(date +%Y%m%d-%H%M%S)"
SAFE_PATH_RE='^/[A-Za-z0-9._/-]+$'

# ---- account + home -------------------------------------------------------
if ! printf '%s' "$ACCT" | grep -qE '^[a-z_][a-z0-9_-]{0,31}$'; then
	echo "ERROR (4): account name malformed" >&2; exit 4
fi
ACCT_UID="$(id -u "$ACCT" 2>/dev/null || true)"
if [ -z "$ACCT_UID" ]; then echo "ERROR (4): account $ACCT not found" >&2; exit 4; fi
if [ "$ACCT_UID" = 0 ]; then echo "ERROR (4): refusing to run the watch as root" >&2; exit 4; fi
if [ -n "$HOME_OVERRIDE" ]; then
	ACCT_HOME="$HOME_OVERRIDE"
else
	command -v getent >/dev/null 2>&1 || { echo "ERROR (4): getent missing" >&2; exit 4; }
	ACCT_HOME="$(getent passwd "$ACCT" | cut -d: -f6)"
fi
ACCT_HOME="${ACCT_HOME%/}"
if ! printf '%s' "$ACCT_HOME" | grep -qE "$SAFE_PATH_RE" || [ ! -d "$ACCT_HOME" ]; then
	echo "ERROR (4): home of $ACCT not found or unusable" >&2; exit 4
fi
W="$ACCT_HOME/$WATCH_DIR_NAME"
SHOW="~$ACCT/$WATCH_DIR_NAME"

if [ "$(id -u)" != "$ACCT_UID" ] && ! command -v runuser >/dev/null 2>&1; then
	echo "ERROR (4): runuser missing — cannot act as $ACCT" >&2; exit 4
fi
# Everything under the account's home is touched AS the account, so a symlink
# planted there can never turn a root write into a write elsewhere.
as_account() {
	if [ "$(id -u)" = "$ACCT_UID" ]; then "$@"; else runuser -u "$ACCT" -- "$@"; fi
}
file_meta() { # path -> "<octal mode> <owner uid>" (GNU stat, BSD fallback)
	stat -c '%a %u' "$1" 2>/dev/null || stat -f '%Lp %u' "$1" 2>/dev/null
}
home_owner="$(file_meta "$ACCT_HOME" | cut -d' ' -f2)"
if [ "$home_owner" != "$ACCT_UID" ]; then
	echo "ERROR (4): home of $ACCT is not owned by $ACCT — refusing" >&2; exit 4
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/fy-watch-installer.XXXXXX")"  # explicit: BSD mktemp ignores TMPDIR without a template
trap 'rm -rf "$TMP"' EXIT

# A symlink at the watch dir, etc/, bin/, state/ or the spool dir could steer a write (or the
# spool) to a place of the account's choosing — refuse instead of following it. The spool path
# must also be a plain directory when it exists.
refuse_symlinks() {
	local rel
	for rel in "" /etc /bin /bin/lib /state "/$SPOOL_REL"; do
		if as_account test -L "$W$rel"; then
			echo "ERROR (5): $SHOW$rel is a symlink — refusing, nothing written" >&2; exit 5
		fi
	done
	if as_account test -e "$W/$SPOOL_REL" && ! as_account test -d "$W/$SPOOL_REL"; then
		echo "ERROR (5): $SHOW/$SPOOL_REL is not a directory — refusing, nothing written" >&2; exit 5
	fi
}
# route_file_mode <name under bin/> -> the mode the file gets: lib files are only sourced (600), the two scripts run (700)
route_file_mode() { case "$1" in lib/*) echo 600 ;; *) echo 700 ;; esac; }
ensure_layout() {
	refuse_symlinks
	as_account mkdir -p "$W/bin/lib" "$W/etc" "$W/state" "$W/log" "$W/backup" "$W/$SPOOL_REL"
	as_account chmod 700 "$W" "$W/bin" "$W/bin/lib" "$W/etc" "$W/state" "$W/log" "$W/backup"
	as_account chmod "$FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST" "$W/$SPOOL_REL"
}

# ---- mode: relay-secrets (stdin: token, URL, then lib/notify-config.sh base64) ----
# Who touches what: the SITE account (as_account) creates etc/notify-relay/ and
# writes token and url with their final modes (dir 750, files 640). Root only
# hands ownership over (chown 0:<group of the watch dir>) and never writes, chmods
# or removes anything inside the site's tree. The path of a site-owned tree can
# be swapped for a symlink at any moment, so root works on OPEN FILE
# DESCRIPTORS: it opens the three entries, checks the opened object itself
# (stat -L on /dev/fd/N: regular file / directory, link count 1 for files,
# owner = the site account, the inode seen just before), and
# chowns through /dev/fd/N, which always reaches the checked object. Any
# mismatch stops (exit 11) and leaves everything as it is (root never deletes
# there). Last, the three paths are checked the way the sender checks them.
if [ "$MODE" = relay-secrets ]; then
	IFS= read -r RS_TOKEN || true
	IFS= read -r RS_URL || true
	IFS= read -r CONFIG_B64 || true
	for rel in "" /etc "/$CONF_REL"; do
		if as_account test -L "$W$rel"; then
			echo "ERROR (5): $SHOW$rel is a symlink — refusing, nothing written" >&2; exit 5
		fi
	done
	if ! as_account test -d "$W"; then
		echo "ERROR (5): no watch dir $SHOW — run the install first" >&2; exit 5
	fi
	mkdir -p "$TMP/lib"
	printf '%s' "$CONFIG_B64" | base64 -d > "$TMP/$CONFIG_REL" 2>/dev/null || true
	if [ ! -s "$TMP/$CONFIG_REL" ] || ! bash -n "$TMP/$CONFIG_REL" 2>/dev/null; then
		echo "ERROR (2): received notify-config.sh is empty or fails bash -n" >&2; exit 2
	fi
	# shellcheck disable=SC1090  # decoded into $TMP just above
	. "$TMP/$CONFIG_REL"
	[[ "$RS_TOKEN" =~ $FYD_NOTIFY_TOKEN_PATTERN ]] || { echo "ERROR (4): line 1 is not a valid token — nothing written" >&2; exit 4; }
	[[ "$RS_URL" =~ $FYD_NOTIFY_URL_PATTERN ]] || { echo "ERROR (4): line 2 is not a valid URL — nothing written" >&2; exit 4; }
	# The group of the files is the group of the watch dir (the site account's own group): the sender reads them as the site account.
	RS_GID="$(stat -c '%g' "$W" 2>/dev/null || stat -f '%g' "$W" 2>/dev/null || true)"
	if ! [[ "$RS_GID" =~ ^[0-9]+$ ]] || [ "$RS_GID" = 0 ]; then
		echo "ERROR (5): the group of the watch dir is unusable (missing or root) — nothing written" >&2; exit 5
	fi
	RS_OWNER_UID=0
	# Test mode only (a fake home is passed only under SKIP_SSH): a non-root test user cannot become owner 0.
	if [ -n "$HOME_OVERRIDE" ]; then RS_OWNER_UID="$(id -u)"; fi
	RD="$W/$CONF_REL"
	TOKEN_NAME="$FYD_NOTIFY_TOKEN_FILE_NAME"; URL_NAME="$FYD_NOTIFY_URL_FILE_NAME"
	if [ "$DRY_RUN" = 1 ]; then
		echo "would install: $TOKEN_NAME ($FYD_NOTIFY_CONF_FILE_MODE) and $URL_NAME ($FYD_NOTIFY_CONF_FILE_MODE) in $CONF_REL ($FYD_NOTIFY_CONF_DIR_MODE), owner $RS_OWNER_UID, group $RS_GID"
		exit 0
	fi
	as_account bash -c 'umask 077; mkdir -p "$1" && chmod "$2" "$1"' _ "$RD" "$FYD_NOTIFY_CONF_DIR_MODE"
	printf '%s\n' "$RS_TOKEN" | as_account bash -c 'umask 077; t="$(mktemp "$1/.inst.XXXXXX")" && cat > "$t" && chmod "$2" "$t" && mv -f "$t" "$1/$3"' _ "$RD" "$FYD_NOTIFY_CONF_FILE_MODE" "$TOKEN_NAME"
	printf '%s\n' "$RS_URL" | as_account bash -c 'umask 077; t="$(mktemp "$1/.inst.XXXXXX")" && cat > "$t" && chmod "$2" "$t" && mv -f "$t" "$1/$3"' _ "$RD" "$FYD_NOTIFY_CONF_FILE_MODE" "$URL_NAME"
	state_of() { # [-L] path -> "type|links|inode|uid|gid|mode", lower case
		local follow=""
		if [ "$1" = -L ]; then follow=-L; shift; fi
		# LC_ALL=C: GNU stat prints %F in the locale's language ("regular file" only in C); the words below are compared as English.
		{ LC_ALL=C stat $follow -c '%F|%h|%i|%u|%g|%a' "$1" 2>/dev/null || LC_ALL=C stat $follow -f '%HT|%l|%i|%u|%g|%Lp' "$1" 2>/dev/null; } | LC_ALL=C tr 'A-Z' 'a-z'
	}
	field_of() { printf '%s' "$1" | cut -d'|' -f"$2"; }
	rs_stop() { echo "ERROR (11): $1 — stopped, nothing removed or changed further" >&2; exit 11; }
	INO_DIR="$(field_of "$(state_of "$RD")" 3)"
	INO_TOKEN="$(field_of "$(state_of "$RD/$TOKEN_NAME")" 3)"
	INO_URL="$(field_of "$(state_of "$RD/$URL_NAME")" 3)"
	# (The mode is not read from the descriptor: some systems report the open mode there. It is checked on the paths at the end.)
	fd_check() { # fd type inode: the OPENED object, not the path
		local st
		st="$(state_of -L "/dev/fd/$1")" || return 1
		[ "$(field_of "$st" 1)" = "$2" ] && [ "$(field_of "$st" 4)" = "$ACCT_UID" ] && [ "$(field_of "$st" 3)" = "$3" ] \
			&& { [ "$2" = directory ] || [ "$(field_of "$st" 2)" = 1 ]; }
	}
	# Root opens the three entries only with O_NOFOLLOW|O_NONBLOCK|O_NOCTTY (the directory also O_DIRECTORY), so a
	# symlink, a FIFO or a device put there after the look at the path is refused at the open and never waited on or
	# opened. perl does the open (bash cannot pass these flags) and hands them on as fds 7, 8, 9 to the check below.
	command -v perl >/dev/null 2>&1 || rs_stop "perl is missing — nothing opened"
	# (Plain quoted strings, not here-documents: a here-document needs a temp file, which the mutation sandbox refuses after the `cd /` above.)
	RS_PERL_OPEN='use strict; use Fcntl; use POSIX ();
$^F = 255;
my @want = ([7, $ARGV[0], O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_NOCTTY],
            [8, $ARGV[1], O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_NOCTTY],
            [9, $ARGV[2], O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_NONBLOCK]);
my @keep;
for my $w (@want) {
	sysopen(my $h, $w->[1], $w->[2]) or exit 11;
	my $fd = fileno($h);
	if ($fd == $w->[0]) { push @keep, $h; next; }
	POSIX::dup2($fd, $w->[0]) or exit 11;
	close $h;
}
splice(@ARGV, 0, 3);
exec { $ARGV[0] } @ARGV or exit 11;'
	RS_AFTER_OPEN='fd_check 7 "regular file" "$INO_TOKEN" || rs_stop "token is not the regular, single-link, site-owned file just written"
fd_check 8 "regular file" "$INO_URL" || rs_stop "url is not the regular, single-link, site-owned file just written"
fd_check 9 directory "$INO_DIR" || rs_stop "the secret directory is not the site-owned directory just made"
for fd in 7 8 9; do
	chown "0:$RS_GID" "/dev/fd/$fd" || rs_stop "chown failed"
done'
	export ACCT_UID INO_DIR INO_TOKEN INO_URL RS_GID
	perl -e "$RS_PERL_OPEN" "$RD/$TOKEN_NAME" "$RD/$URL_NAME" "$RD" bash -c "$(declare -f state_of field_of rs_stop fd_check); $RS_AFTER_OPEN" \
		|| rs_stop "a relay entry could not be opened safely, or failed the check on the opened object"
	for spec in "$CONF_REL:directory:$FYD_NOTIFY_CONF_DIR_MODE:$INO_DIR" "$CONF_REL/$TOKEN_NAME:regular file:$FYD_NOTIFY_CONF_FILE_MODE:$INO_TOKEN" "$CONF_REL/$URL_NAME:regular file:$FYD_NOTIFY_CONF_FILE_MODE:$INO_URL"; do
		st="$(state_of "$W/${spec%%:*}")" || rs_stop "cannot stat ${spec%%:*}"
		rest="${spec#*:}"; want_type="${rest%%:*}"; rest="${rest#*:}"; want_mode="${rest%%:*}"; want_ino="${rest#*:}"
		if [ "$(field_of "$st" 1)" != "$want_type" ] || [ "$(field_of "$st" 4)" != "$RS_OWNER_UID" ] \
			|| [ "$(field_of "$st" 5)" != "$RS_GID" ] || [ "$(field_of "$st" 6)" != "$want_mode" ] \
			|| [ "$(field_of "$st" 3)" != "$want_ino" ]; then
			rs_stop "${spec%%:*} is not owner $RS_OWNER_UID group $RS_GID mode $want_mode as placed"
		fi
	done
	echo "installed: $TOKEN_NAME ($FYD_NOTIFY_CONF_FILE_MODE), $URL_NAME ($FYD_NOTIFY_CONF_FILE_MODE) in $CONF_REL ($FYD_NOTIFY_CONF_DIR_MODE); owner root, group of the watch dir (values not shown)"
	exit 0
fi

# ---- crontab helpers -------------------------------------------------------
HAD_CRONTAB=0
ORIG_HAD_CRONTAB=0  # captured right after reading "before"; read_crontab overwrites HAD_CRONTAB
# read_crontab <out file> [critical]; sets HAD_CRONTAB. Without "critical" a
# read failure happens before any write (exit 9, nothing written); with it,
# the crontab has already been written and its state is unknown (exit 10).
read_crontab() {
	# LC_ALL=C: the "no crontab" answer below is compared as English words.
	if LC_ALL=C crontab -u "$ACCT" -l > "$1" 2> "$TMP/cl.err"; then
		HAD_CRONTAB=1
	elif grep -qi 'no crontab' "$TMP/cl.err"; then
		: > "$1"; HAD_CRONTAB=0
	elif [ "${2:-}" = critical ]; then
		echo "CRITICAL (10): cannot re-read the crontab of $ACCT after writing it — state unknown." >&2
		echo "              Check it by hand. Backup: $CRONTAB_BAK_SHOW" >&2
		exit 10
	else
		echo "ERROR (9): cannot read the crontab of $ACCT — nothing written" >&2; exit 9
	fi
}
outside_block() { LC_ALL=C awk -v b="$BEGIN_MARK" -v e="$END_MARK" \
	'inb==0 && $0==b {inb=1; next} inb==1 && $0==e {inb=0; next} inb==0 {print}' "$1"; }
the_block() { LC_ALL=C awk -v b="$BEGIN_MARK" -v e="$END_MARK" \
	'inb==0 && $0==b {inb=1} inb==1 {print} inb==1 && $0==e {inb=0}' "$1"; }
count_line() { LC_ALL=C awk -v m="$2" '$0==m {n++} END {print n+0}' "$1"; }
line_no() { LC_ALL=C awk -v m="$2" '$0==m {print NR; exit}' "$1"; }
check_markers() { # $1 file -> sets NB; exits 9 on malformed
	NB="$(count_line "$1" "$BEGIN_MARK")"
	local ne; ne="$(count_line "$1" "$END_MARK")"
	if [ "$NB" -gt 1 ] || [ "$ne" -gt 1 ] || [ "$NB" != "$ne" ]; then
		echo "ERROR (9): crontab markers malformed (BEGIN=$NB END=$ne) — nothing written" >&2; exit 9
	fi
	if [ "$NB" = 1 ] && [ "$(line_no "$1" "$BEGIN_MARK")" -gt "$(line_no "$1" "$END_MARK")" ]; then
		echo "ERROR (9): crontab END marker precedes BEGIN — nothing written" >&2; exit 9
	fi
}

# Only changed lines, never co-tenant context lines.
show_crontab_diff() { diff -U0 "$1" "$2" | grep -vE '^(---|\+\+\+) ' || true; }

restore_crontab() {
	echo "--- restoring the original crontab ---" >&2
	# Someone else may have edited the crontab since our verification read;
	# restoring now would silently discard their change.
	read_crontab "$TMP/prerestore" critical
	if ! cmp -s "$TMP/after" "$TMP/prerestore"; then
		echo "CRITICAL (10): the crontab changed again after our write — NOT restoring over it." >&2
		echo "              Check it by hand. Backup: $CRONTAB_BAK_SHOW" >&2
		exit 10
	fi
	if [ "$ORIG_HAD_CRONTAB" = 1 ]; then
		crontab -u "$ACCT" "$TMP/before" || true
	else
		crontab -u "$ACCT" -r 2>/dev/null || true
	fi
	read_crontab "$TMP/restored" critical
	if cmp -s "$TMP/before" "$TMP/restored"; then
		echo "restored: crontab of $ACCT is byte-identical to the backup ($CRONTAB_BAK_SHOW)" >&2
	else
		echo "CRITICAL (10): restore could not be verified. Backup: $CRONTAB_BAK_SHOW" >&2
		exit 10
	fi
}

# write_and_verify <new file> <expect: present|absent>
write_and_verify() {
	# Co-tenants share this crontab: if it changed since the "before" snapshot
	# the new file was built from, writing would discard their edit.
	read_crontab "$TMP/recheck"
	if ! cmp -s "$TMP/before" "$TMP/recheck"; then
		echo "ERROR (9): the crontab of $ACCT changed while this installer ran — nothing written." >&2
		echo "           Re-run the installer." >&2
		exit 9
	fi
	crontab -u "$ACCT" "$1" || true
	read_crontab "$TMP/after" critical
	local why=""
	outside_block "$TMP/before" > "$TMP/out.before"
	outside_block "$TMP/after" > "$TMP/out.after" || true
	if ! cmp -s "$TMP/out.before" "$TMP/out.after"; then
		why="lines outside the markers changed"
	elif [ "$2" = present ]; then
		the_block "$TMP/after" > "$TMP/block.after"
		if [ "$(count_line "$TMP/after" "$BEGIN_MARK")" != 1 ] || ! cmp -s "$TMP/block" "$TMP/block.after"; then
			why="block not present exactly once as intended"
		fi
	elif [ "$(count_line "$TMP/after" "$BEGIN_MARK")" != 0 ] || [ "$(count_line "$TMP/after" "$END_MARK")" != 0 ]; then
		why="block still present"
	fi
	if [ -n "$why" ]; then
		echo "ERROR (7): crontab verification failed: $why" >&2
		echo "           (a co-tenant edit made in the same instant would be rolled back too —" >&2
		echo "            compare the crontab with the backup below after the restore)" >&2
		restore_crontab
		exit 7
	fi
	echo "verified: lines outside the markers identical before/after"
}

# ---- mode: uninstall -------------------------------------------------------
# Uninstall crontab backups live in the account home (the watch dir is being
# removed), one per uninstall. Keep the newest 3 regular files of exactly the
# name shape written above (the timestamps sort as names, LC_ALL=C); never a
# symlink, never any other name. Runs as the account, from inside the home
# verified above, removing "./<name>". A failure is reported, never fatal.
prune_uninstall_backups() {
	as_account env LC_ALL=C bash -c '
		cd -P -- "$1" || exit 1
		k=()
		for b in metal-fy-watch-crontab.bak-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]; do
			if [ -f "$b" ] && [ ! -L "$b" ]; then k+=("$b"); fi
		done
		n=$(( ${#k[@]} - 3 )); i=0; r=0
		while [ "$i" -lt "$n" ]; do rm -f -- "./${k[$i]}" || r=1; i=$((i + 1)); done
		exit "$r"' _ "$ACCT_HOME" \
		|| echo "WARNING: could not prune old ~$ACCT/metal-fy-watch-crontab.bak-* (left as is)" >&2
}

if [ "$MODE" = uninstall ]; then
	echo "--- crontab of $ACCT ---"
	read_crontab "$TMP/before"; ORIG_HAD_CRONTAB="$HAD_CRONTAB"
	check_markers "$TMP/before"
	CRONTAB_BAK="$ACCT_HOME/metal-fy-watch-crontab.bak-$TS"
	CRONTAB_BAK_SHOW="~$ACCT/metal-fy-watch-crontab.bak-$TS"
	if [ "$NB" = 0 ]; then
		echo "no metal-fy-external-watch block — crontab left untouched"
	else
		outside_block "$TMP/before" > "$TMP/new"
		show_crontab_diff "$TMP/before" "$TMP/new"
	fi
	if as_account test -e "$W"; then echo "would remove: $SHOW/"; else echo "$SHOW/ not present"; fi
	if [ "$DRY_RUN" = 1 ]; then echo; echo "DRY-RUN: nothing written."; exit 0; fi
	if [ "$NB" = 1 ]; then
		as_account bash -c 'umask 077; cat > "$1"' _ "$CRONTAB_BAK" < "$TMP/before"
		echo "backup: $CRONTAB_BAK_SHOW"
		write_and_verify "$TMP/new" absent
		prune_uninstall_backups
	fi
	if as_account test -e "$W"; then as_account rm -rf -- "$W"; echo "removed: $SHOW/"; fi
	echo "OK: external watch uninstalled"
	exit 0
fi

[ "$MODE" = install ] || { echo "ERROR: unknown mode" >&2; exit 2; }

# ---- mode: install (stdin: validator host, then one base64 line per file of ROUTE_FILES) ----
IFS= read -r VHOST || true
if ! printf '%s' "$VHOST" | grep -qE '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$'; then
	echo "ERROR (2): validator host value missing or malformed" >&2; exit 2
fi
# Every name is shape-checked before it is used as a path; a repeated name or a missing config is refused.
[ -n "$ROUTE_FILES" ] || { echo "ERROR (2): no route files named" >&2; exit 2; }
SEEN_FILES=" "
HAS_CONFIG=0
for rel in $ROUTE_FILES; do
	if ! printf '%s' "$rel" | grep -qE "$ROUTE_FILE_SHAPE_RE"; then
		echo "ERROR (2): route file name malformed" >&2; exit 2
	fi
	case "$SEEN_FILES" in *" $rel "*) echo "ERROR (2): route file named twice" >&2; exit 2 ;; esac
	SEEN_FILES="$SEEN_FILES$rel "
	[ "$rel" != "$CONFIG_REL" ] || HAS_CONFIG=1
done
[ "$HAS_CONFIG" = 1 ] || { echo "ERROR (2): $CONFIG_REL is not among the route files" >&2; exit 2; }
mkdir -p "$TMP/lib"
for rel in $ROUTE_FILES; do
	IFS= read -r FILE_B64 || true
	printf '%s' "$FILE_B64" | base64 -d > "$TMP/$rel" 2>/dev/null || true
	if [ ! -s "$TMP/$rel" ] || ! bash -n "$TMP/$rel" 2>/dev/null; then
		echo "ERROR (2): received $rel is empty or fails bash -n" >&2; exit 2
	fi
done
# The route's values (spool mode, flush schedule) come from the received definition table.
# shellcheck disable=SC1090  # decoded into $TMP just above
. "$TMP/$CONFIG_REL"
FLUSH_CRON_LINE="${FYD_NOTIFY_FLUSH_CRON_SCHEDULE} ${CRON_ENV} /bin/bash ${CRON_WATCH_HOME}/bin/notify-flush.sh ${CRON_LOG_REDIRECT}"
printf '%s\n' "$BEGIN_MARK" "$WATCH_CRON_LINE" "$FLUSH_CRON_LINE" "$END_MARK" > "$TMP/block"
refuse_symlinks

echo "--- validator.json location ---"
if [ -n "$API_DIR_OVERRIDE" ]; then
	API_DIR="${API_DIR_OVERRIDE%/}"
	echo "using FY_WEB_API_DIR override"
else
	WRAPPER="$ACCT_HOME/bin/receive-metal-push"
	if ! as_account test -f "$WRAPPER"; then
		echo "ERROR (6): push wrapper not found under ~$ACCT/bin — pass FY_WEB_API_DIR" >&2; exit 6
	fi
	CANDS="$(as_account sed -nE "s/^[[:space:]]*__fy_root='([^']+)'[[:space:]]*\$/\\1/p" "$WRAPPER" \
		| sed 's|/*$||' | sort -u || true)"
	N="$(printf '%s\n' "$CANDS" | grep -c . || true)"
	if [ "$N" -ne 1 ]; then
		echo "ERROR (6): push wrapper names $N distinct __fy_root dirs — pass FY_WEB_API_DIR" >&2; exit 6
	fi
	API_DIR="$CANDS"
	echo "detected from the push wrapper (__fy_root)"
fi
if ! printf '%s' "$API_DIR" | grep -qE "$SAFE_PATH_RE"; then
	echo "ERROR (6): api dir must be an absolute path of [A-Za-z0-9._/-]" >&2; exit 6
fi
if ! as_account test -d "$API_DIR"; then
	echo "ERROR (6): api dir does not exist or is not reachable by $ACCT" >&2; exit 6
fi
VJSON="$API_DIR/validator.json"
if as_account test -r "$VJSON"; then
	echo "validator.json: readable by $ACCT"
else
	echo "WARNING: validator.json not readable by $ACCT yet — the fresh check will FAIL until it is" >&2
fi

echo "--- public status file (WATCH_PUBLIC_STATUS) ---"
PUBSTAT_RE='^/[A-Za-z0-9._/-]+[.]json$'
pubstat_ok() { printf '%s' "$1" | grep -qE "$PUBSTAT_RE" && ! printf '%s' "$1" | grep -qE '(^|/)[.][.]?(/|$)|//'; }
PUBSTAT=""
case "$PUBSTAT_REQ" in
	off)  echo "public status: disabled (WATCH_PUBLIC_STATUS=off)" ;;
	auto) PUBSTAT="$API_DIR/watch-status.json"
	      echo "public status: enabled — watch-status.json in the api dir of validator.json (auto)" ;;
	"")
		OLD="$(as_account sed -n 's/^WATCH_PUBLIC_STATUS=//p' "$W/etc/watch.env" 2>/dev/null | tail -n 1 || true)"
		if [ -n "$OLD" ] && pubstat_ok "$OLD"; then
			PUBSTAT="$OLD"; echo "public status: enabled — kept from the installed watch.env"
		else
			echo "public status: disabled (not configured; WATCH_PUBLIC_STATUS=auto enables it)"
		fi ;;
	*)    PUBSTAT="$PUBSTAT_REQ"; echo "public status: enabled — explicit path" ;;
esac
if [ -n "$PUBSTAT" ]; then
	if ! pubstat_ok "$PUBSTAT"; then
		echo "ERROR (6): WATCH_PUBLIC_STATUS must be an absolute *.json path of [A-Za-z0-9._/-] without . or .. segments" >&2; exit 6
	fi
	if ! as_account test -d "${PUBSTAT%/*}" || ! as_account test -w "${PUBSTAT%/*}"; then
		echo "ERROR (6): the public status file's directory does not exist or is not writable by $ACCT" >&2; exit 6
	fi
fi

{
	echo "# metal-fy-watch config — written by scripts/install-web-host-external-watch.sh"
	echo "# Strict KEY=VALUE, never sourced. Host-specific: never commit. Mode 600."
	echo "VALIDATOR_HOST=$VHOST"
	echo "VALIDATOR_JSON=$VJSON"
	[ -z "$PUBSTAT" ] || echo "WATCH_PUBLIC_STATUS=$PUBSTAT"
} > "$TMP/watch.env"

echo
echo "--- files under $SHOW/ ---"
CHANGED=""
plan_file() { # rel src
	local rel="$1" src="$2"
	if ! as_account test -e "$W/$rel"; then
		echo "$rel: new"; CHANGED="$CHANGED $rel"
	elif as_account cmp -s - "$W/$rel" < "$src"; then
		echo "$rel: unchanged"
	else
		CHANGED="$CHANGED $rel"
		if [ "$rel" = etc/watch.env ]; then
			# Names of changed keys only: values are host-specific.
			as_account cat "$W/$rel" > "$TMP/installed.cur"
			echo "$rel: update (changed keys: $(diff "$TMP/installed.cur" "$src" \
				| sed -nE 's/^[<>] ([A-Z_][A-Z0-9_]*)=.*/\1/p' | sort -u | tr '\n' ' '))"
		else
			echo "$rel: update"
			as_account cat "$W/$rel" > "$TMP/installed.cur"
			diff -u --label "$rel (installed)" --label "$rel (repo)" "$TMP/installed.cur" "$src" || true
		fi
	fi
}
# etc/watch.env goes FIRST: the new watch rejects a key it no longer knows, so the config written here (only the
# keys this installer knows) must be in place before the new scripts are. A key of an older install is dropped
# because watch.env is written whole from the values above, never edited line by line.
plan_file etc/watch.env "$TMP/watch.env"
for rel in $ROUTE_FILES; do plan_file "bin/$rel" "$TMP/$rel"; done
if as_account test -d "$W/$SPOOL_REL"; then echo "$SPOOL_REL: exists"; else echo "$SPOOL_REL: new"; fi

# plan_crontab: snapshot the crontab ("before") and build the new one. Called
# as late as possible (after the self-test) so the window in which a co-tenant
# edit could race us is minimal; write_and_verify re-checks it anyway.
plan_crontab() {
	read_crontab "$TMP/before"; ORIG_HAD_CRONTAB="$HAD_CRONTAB"
	check_markers "$TMP/before"
	CRON_UP_TO_DATE=0
	if [ "$NB" = 1 ]; then
		the_block "$TMP/before" > "$TMP/block.before"
		if cmp -s "$TMP/block" "$TMP/block.before"; then CRON_UP_TO_DATE=1; fi
		LC_ALL=C awk -v b="$BEGIN_MARK" -v e="$END_MARK" -v blk="$TMP/block" '
			inb==0 && $0==b { while ((getline l < blk) > 0) print l; inb=1; next }
			inb==1 { if ($0==e) inb=0; next }
			{ print }' "$TMP/before" > "$TMP/new"
	else
		cat "$TMP/before" > "$TMP/new"
		if [ -s "$TMP/new" ] && [ "$(tail -c 1 "$TMP/new" | od -An -c | tr -d ' ')" != '\n' ]; then
			printf '\n' >> "$TMP/new"
		fi
		cat "$TMP/block" >> "$TMP/new"
	fi
	if [ "$CRON_UP_TO_DATE" = 1 ]; then
		echo "crontab block: already up to date"
	else
		show_crontab_diff "$TMP/before" "$TMP/new"
	fi
}

if [ "$DRY_RUN" = 1 ]; then
	echo
	echo "--- crontab of $ACCT ---"
	plan_crontab
	echo
	echo "DRY-RUN: nothing written."
	exit 0
fi

echo
echo "--- installing ---"
ensure_layout
for rel in $CHANGED; do
	case "$rel" in
		bin/*) mode="$(route_file_mode "${rel#bin/}")"; src="$TMP/${rel#bin/}" ;;
		*)     mode=600; src="$TMP/watch.env" ;;
	esac
	if as_account test -e "$W/$rel"; then
		as_account bash -c 'umask 077; cat "$1" > "$2"' _ "$W/$rel" "$W/backup/$(basename "$rel").bak-$TS"
	fi
	as_account bash -c 'umask 077; t="$(mktemp "$1/.inst.XXXXXX")" && cat > "$t" && chmod "$2" "$t" && mv -f "$t" "$3"' \
		_ "$(dirname "$W/$rel")" "$mode" "$W/$rel" < "$src"
	echo "wrote $rel ($mode)"
done

echo
echo "--- layout verification ---"
BAD=0
LAYOUT_SPECS=".:700 bin:700 bin/lib:700 etc:700 state:700 log:700 backup:700 $SPOOL_REL:$FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST etc/watch.env:600"
for rel in $ROUTE_FILES; do LAYOUT_SPECS="$LAYOUT_SPECS bin/$rel:$(route_file_mode "$rel")"; done
for spec in $LAYOUT_SPECS; do
	rel="${spec%%:*}"; want="${spec##*:}"
	[ "$rel" = . ] && p="$W" || p="$W/$rel"
	got="$(file_meta "$p" || true)"
	if [ -L "$p" ] || [ "$got" != "$want $ACCT_UID" ]; then
		echo "  BAD $rel (want $want owner $ACCT)" >&2; BAD=1
	fi
done
if [ "$BAD" = 1 ]; then echo "ERROR (11): layout verification failed" >&2; exit 11; fi
echo "modes/owner OK (dirs 700, scripts 700, lib 600, etc/watch.env 600, spool $FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST, owner $ACCT)"

echo
echo "--- self-test (one run, FY_LIVE unset: nothing is sent) ---"
set +e
as_account env -i HOME="$ACCT_HOME" PATH="$SELFTEST_PATH" LANG=C.UTF-8 \
	FYD_NOTIFY_CONF_DIR="$W/$CONF_REL" FYD_NOTIFY_SPOOL_DIR="$W/$SPOOL_REL" \
	/bin/bash "$W/bin/external-watch.sh" > "$TMP/st.out" 2> "$TMP/st.err"
ST_RC=$?
set -e
# Account-controlled bytes: control characters (terminal escapes) are
# dropped before they reach the operator's terminal; UTF-8 text is kept.
no_ctrl() { LC_ALL=C tr -d '\000-\010\013-\037\177'; }
sed 's/^/  watch: /' "$TMP/st.err" | no_ctrl
if [ "$ST_RC" -ne 0 ]; then
	echo "watch self-test failed: rc=$ST_RC (crontab not armed)" >&2
	exit 8
fi
ST_LOG="$(as_account tail -n 1 "$W/log/watch.log" 2>/dev/null | no_ctrl || true)"
echo "  log: ${ST_LOG:-(no log line)}"
case "$ST_LOG" in
	*=FAIL*) echo "WARNING: a check FAILed in the self-test — the first live run (within 5 min) may push an alert" >&2 ;;
esac

echo
echo "--- crontab of $ACCT ---"
plan_crontab
if [ "$CRON_UP_TO_DATE" = 1 ]; then
	echo "already up to date — crontab not rewritten"
else
	CRONTAB_BAK="$W/backup/crontab.bak-$TS"
	CRONTAB_BAK_SHOW="$SHOW/backup/crontab.bak-$TS"
	as_account bash -c 'umask 077; cat > "$1"' _ "$CRONTAB_BAK" < "$TMP/before"
	echo "backup: $CRONTAB_BAK_SHOW"
	write_and_verify "$TMP/new" present
	echo "armed: watch */5 and notify flush ($FYD_NOTIFY_FLUSH_CRON_SCHEDULE) as $ACCT"
fi

echo
echo "OK: external watch installed under $SHOW/"
REMOTE_EOF

if [ "$PRINT_REMOTE" -eq 1 ]; then
	printf '%s\n' "$REMOTE_SCRIPT"
	exit 0
fi

SKIP_SSH="${SKIP_SSH:-0}"
WEB_HOST="${WEB_HOST:-}"
WEB_HOST_USER="${WEB_HOST_USER:-root}"
WEB_HOST_KEY="${WEB_HOST_KEY:-}"
WATCH_ACCOUNT="${WATCH_ACCOUNT:-}"
VALIDATOR_HOST="${VALIDATOR_HOST:-}"
FY_WEB_API_DIR="${FY_WEB_API_DIR:-}"
WATCH_PUBLIC_STATUS="${WATCH_PUBLIC_STATUS:-}"
WATCH_SRC="${REPO_ROOT}/scripts/external-watch.sh"
RELAY_TOKEN_FILE="${RELAY_TOKEN_FILE:-}"
RELAY_URL_FILE="${RELAY_URL_FILE:-}"
T_HOME="" T_PATH=""
if [ "$SKIP_SSH" = 1 ]; then
	T_HOME="${SKIP_SSH_HOME:-}"
	T_PATH="${SKIP_SSH_SELFTEST_PATH:-}"
	WATCH_SRC="${SKIP_SSH_WATCH_SRC:-$WATCH_SRC}"
fi

die2() { echo "ERROR (2): $*" >&2; exit 2; }

# route_src <name under bin/> -> the Mac path of that file (the watch may be replaced in test mode).
route_src() { if [ "$1" = external-watch.sh ]; then printf '%s' "$WATCH_SRC"; else printf '%s' "$REPO_ROOT/scripts/$1"; fi; }
# check_source <path> <label>: present, non-empty, parses.
check_source() {
	if [ ! -s "$1" ] || ! bash -n "$1" 2>/dev/null; then
		die2 "source script missing or fails bash -n: $2"
	fi
}

# ---- local preconditions (values checked, never printed) -------------------
if [ -z "$WATCH_ACCOUNT" ]; then
	die2 "WATCH_ACCOUNT required: the web host account that owns the job (WATCH_ACCOUNT=<web host account>)"
fi
if ! printf '%s' "$WATCH_ACCOUNT" | grep -qE '^[a-z_][a-z0-9_-]{0,31}$'; then
	die2 "WATCH_ACCOUNT malformed"
fi
if [ -n "$FY_WEB_API_DIR" ] && ! printf '%s' "$FY_WEB_API_DIR" | grep -qE '^/[A-Za-z0-9._/-]+$'; then
	die2 "FY_WEB_API_DIR must be an absolute path of [A-Za-z0-9._/-]"
fi
case "$WATCH_PUBLIC_STATUS" in
	""|auto|off) ;;
	*) if ! printf '%s' "$WATCH_PUBLIC_STATUS" | grep -qE '^/[A-Za-z0-9._/-]+[.]json$' \
		|| printf '%s' "$WATCH_PUBLIC_STATUS" | grep -qE '(^|/)[.][.]?(/|$)|//'; then
		die2 "WATCH_PUBLIC_STATUS must be auto, off, or an absolute *.json path of [A-Za-z0-9._/-]"
	fi ;;
esac
if [ "$SKIP_SSH" != 1 ]; then
	[ -n "$WEB_HOST" ] || die2 "WEB_HOST required"
	[ -n "$WEB_HOST_KEY" ] || die2 "WEB_HOST_KEY required (no default)"
	[ -r "$WEB_HOST_KEY" ] || die2 "WEB_HOST_KEY not readable"
	printf '%s' "$WEB_HOST_USER" | grep -qE '^[a-z_][a-z0-9_-]{0,31}$' || die2 "WEB_HOST_USER malformed"
fi
if [ "$MODE" = install ]; then
	printf '%s' "$VALIDATOR_HOST" | grep -qE '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' \
		|| die2 "VALIDATOR_HOST missing or malformed"
	for rel in $ROUTE_FILES; do check_source "$(route_src "$rel")" "$rel"; done
fi
if [ "$MODE" = relay-secrets ]; then
	check_source "$(route_src "$ROUTE_CONFIG_REL")" "$ROUTE_CONFIG_REL"
	if [ ! -f "$RELAY_TOKEN_FILE" ] || [ ! -r "$RELAY_TOKEN_FILE" ] || [ ! -f "$RELAY_URL_FILE" ] || [ ! -r "$RELAY_URL_FILE" ]; then
		die2 "RELAY_TOKEN_FILE and RELAY_URL_FILE required: readable files holding the relay token and the relay put URL (values are never printed)"
	fi
fi

# mask: replace every host-specific value with a placeholder. Literals (key
# path first, since it may contain a user name, then hosts, then the ssh user)
# reach awk through ENVIRON, not argv. Then any IPv4 dotted quad and anything
# shaped like an IPv6 address is masked generically, so a name ssh resolved
# to an address we never saw is still hidden. Applied to every byte coming
# back from a host.
mask() {
	M1="$WEB_HOST_KEY" M3="$WEB_HOST" M4="$VALIDATOR_HOST" M5="$WEB_HOST_USER" \
	LC_ALL=C awk 'BEGIN {
		n = split("M1 M3 M4 M5", k, " ")
		split("<ssh key>|<web host>|<validator host>|<ssh user>", r, "|")
	}
	{
		for (i = 1; i <= n; i++) {
			v = ENVIRON[k[i]]; if (v == "") continue
			out = ""; s = $0
			while ((p = index(s, v)) > 0) { out = out substr(s, 1, p - 1) r[i]; s = substr(s, p + length(v)) }
			$0 = out s
		}
		gsub(/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/, "<ip>")
		# IPv6: a hex/colon run with >=2 colons that has "::", a hex letter,
		# or >=5 colons. Plain times like 04:53:35 are left alone.
		out = ""; s = $0
		while (match(s, /[0-9A-Fa-f:]+/)) {
			tok = substr(s, RSTART, RLENGTH); t = tok; c = gsub(/:/, ":", t)
			if (c >= 2 && (index(tok, "::") || tok ~ /[A-Fa-f]/ || c >= 5)) tok = "<ip>"
			out = out substr(s, 1, RSTART - 1) tok; s = substr(s, RSTART + RLENGTH)
		}
		print out s
	}'
}

shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR
	-o IdentitiesOnly=yes -o ForwardAgent=no -o ClearAllForwardings=yes)

# web_run <mode>: run the remote half on the web host; stdin is passed through.
web_run() {
	local args
	args="$(shq "$1") $(shq "$DRY_RUN") $(shq "$WATCH_ACCOUNT") $(shq "$FY_WEB_API_DIR") $(shq "$T_HOME") $(shq "$T_PATH") $(shq "$WATCH_PUBLIC_STATUS") $(shq "$ROUTE_FILES")"
	if [ "$SKIP_SSH" = 1 ]; then
		eval "set -- $args"
		bash -c "$REMOTE_SCRIPT" _ "$@"
	else
		ssh -i "$WEB_HOST_KEY" "${SSH_OPTS[@]}" "${WEB_HOST_USER}@${WEB_HOST}" \
			"bash -c $(shq "$REMOTE_SCRIPT") _ ${args}"
	fi
}

echo "==> web host:       <web host> (account $WATCH_ACCOUNT)"
[ "$MODE" = install ] && echo "==> validator host: <validator host> (written to watch.env only; never contacted)"
echo "==> mode:           $MODE$([ "$DRY_RUN" = 1 ] && echo ' (DRY-RUN)')"
echo

if [ "$SKIP_SSH" != 1 ]; then
	set +e
	# Pre-check stderr is discarded, not masked: ssh may print resolved
	# addresses or user names no literal mask knows about.
	ssh -i "$WEB_HOST_KEY" "${SSH_OPTS[@]}" "${WEB_HOST_USER}@${WEB_HOST}" 'exit 0' > /dev/null 2>&1 < /dev/null
	rc=$?
	set -e
	if [ "$rc" -ne 0 ]; then echo "ERROR (3): ssh pre-check failed: <web host> (ssh rc=$rc)" >&2; exit 3; fi
	echo "==> ssh pre-check OK"
fi

if [ "$MODE" = relay-secrets ]; then
	echo "==> relay secrets (token and URL go on stdin only; never shown)"
	set +e
	{ printf '%s\n%s\n' "$(cat "$RELAY_TOKEN_FILE")" "$(cat "$RELAY_URL_FILE")"
	  base64 < "$(route_src "$ROUTE_CONFIG_REL")" | tr -d '\n'; printf '\n'
	} | web_run relay-secrets 2>&1 | mask
	RC="${PIPESTATUS[1]}"
	set -e
	echo
	if [ "$RC" -eq 0 ]; then echo "==> Done."; else echo "==> web host step returned rc=$RC (see above)." >&2; exit "$RC"; fi
	exit 0
fi

if [ "$MODE" = install ]; then
	# stdin: the validator host, then one base64 line per route file (the order of ROUTE_FILES)
	set +e
	{ printf '%s\n' "$VALIDATOR_HOST"
	  for rel in $ROUTE_FILES; do base64 < "$(route_src "$rel")" | tr -d '\n'; printf '\n'; done
	} | web_run install 2>&1 | mask
	RC="${PIPESTATUS[1]}"
	set -e
else
	set +e
	web_run uninstall < /dev/null 2>&1 | mask
	RC="${PIPESTATUS[0]}"
	set -e
fi

echo
if [ "$RC" -eq 0 ]; then
	echo "==> Done."
else
	echo "==> web host step returned rc=$RC (see above)." >&2
	exit "$RC"
fi
