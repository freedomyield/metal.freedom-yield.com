#!/usr/bin/env bash
# tests/install-web-host-external-watch/test-install-web-host-external-watch.sh
#
# scripts/install-web-host-external-watch.sh — the Mac-run installer that puts
# the off-host watchdog and the single notify route's sender on the (multi-tenant)
# web host.
#
# CHAIN: none — no network, no real SSH. Both remote halves run locally under
# SKIP_SSH=1 against a fake account home and a fake `crontab` on PATH; the
# real-mode argv/stdin discipline is checked with a recording `ssh` stub.
# The watch itself is a fixture (SKIP_SSH_WATCH_SRC): this suite does not depend on
# what scripts/external-watch.sh does inside; it checks what the INSTALLER places and
# what env the self-test gives. The fixture loads the installed libs as a set and
# calls fyd_notify (dry), so a missing lib fails the self-test.
# Addresses are RFC5737; the relay token is generated at run time; the URL is an
# .invalid name.
# PRIME_DIRECTIVE: safe.
#
# What must never regress (each is shown to fail under a mutation — see
# mutants-install-web-host-external-watch.sh, run inside safe-run):
#   - co-tenant crontab lines outside the markers stay byte-identical
#   - a failed post-write verification restores the original crontab
#   - re-run is a no-op; a changed block is replaced, never duplicated
#   - the block is exactly 2 lines (watch + flush), both with FY_LIVE=1 and the two place env
#   - bin/ holds exactly the 8 files of the route, lib 600 / scripts 700; the spool dir is 700
#   - --uninstall removes only the block (and the watch dir)
#   - the validator host value, the relay token and URL never reach stdout/stderr/argv
#   - the validator host is never contacted (no ssh to it at all)
#   - no ntfy / topic word in the output, watch.env or the crontab; --copy-topic and --notify-relay are unknown flags
#   - --relay-secrets: owner 0, group = the watch dir's group (root group refused), open-descriptor chown
#   - --dry-run writes nothing
#   - the self-test never runs LIVE
#
# Usage: bash tests/install-web-host-external-watch/test-install-web-host-external-watch.sh
# Exit:  0 all PASS / 1 any FAIL
#
# shellcheck disable=SC2016,SC2034,SC2086
# SC2016/SC2034: assertions are single-quoted strings eval'd by check(), so
# variables expand at assertion time. SC2086: ${EXTRA_ENV} is word-split on
# purpose (it carries VAR=value pairs for env).

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
INSTALLER="${INSTALLER_UNDER_TEST:-$REPO/scripts/install-web-host-external-watch.sh}"
# The route's 8 files the installer must place under bin/ (spec 5.2; the order is the installer's).
ROUTE_FILES="external-watch.sh notify-flush.sh lib/side-effects.sh lib/notify-config.sh lib/notify-text.sh lib/notify-put.sh lib/notify-spool.sh lib/notify-send.sh"
# shellcheck source=../../scripts/lib/notify-config.sh
. "$REPO/scripts/lib/notify-config.sh"

# A SKIP must never read as green in CI (the pre-push check sets CI=true).
skip_or_fail() {
	if [ -n "${CI:-}" ]; then echo "FAIL: $1 (CI must run this suite)"; exit 1; fi
	echo "SKIP: $1"; exit 0
}
for t in jq base64 awk od; do
	command -v "$t" >/dev/null 2>&1 || skip_or_fail "$t not available"
done
if [ "$(id -u)" = 0 ]; then
	skip_or_fail "must not run as root (the installer refuses a root watch account)"
fi

# TMPDIR first: under safe-run only that dir is writable (BSD `mktemp -t` ignores it)
# (no trailing slash: the installer refuses a status path with "//")
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
. "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)/tests/lib/tmpdir-guard.sh"
T="$(tg_make_tmpdir ew-installer-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

# The group id of a path (GNU stat first, then BSD stat; empty when neither can read it).
gid_of() { stat -c '%g' "$1" 2>/dev/null || stat -f '%g' "$1" 2>/dev/null || true; }

# The installer's --relay-secrets refuses a watch dir whose group is 0 (root), rightly. A work dir
# made under a TMPDIR that points into a group-0 dir (macOS: /private/tmp/...) inherits group 0, so
# every relay-secrets check would FAIL for a reason that is the environment's, not the installer's.
# Stop here, once, with the reason - never SKIP (a skipped suite reads as green).
require_nonroot_group_workdir() {
	local gid
	gid="$(gid_of "$1")"
	if ! [[ "$gid" =~ ^[0-9]+$ ]]; then
		echo "FAIL: cannot read the group of the work dir (TMPDIR=$TMP_BASE); set TMPDIR to a dir whose group is not 0 and run again"; exit 1
	fi
	if [ "$gid" = 0 ]; then
		echo "FAIL: TMPDIR points into a dir whose group is 0 (macOS: under /private/tmp, for one); the installer rightly refuses a group-0 watch dir. Set TMPDIR to a dir whose group is not 0 and run again"; exit 1
	fi
}
require_nonroot_group_workdir "$T"

# shellcheck source=../lib/assert.sh
. "$REPO/tests/lib/assert.sh"
ok()  { t_pass "$1"; }
bad() { t_fail "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1${3:+ — $3}"; fi; }

ME="$(id -un)"
VH="203.0.113.57"
JQ_DIR="$(dirname "$(command -v jq)")"

meta() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

# ---- stubs -------------------------------------------------------------------
CRONBIN="$T/cronbin"; STUB="$T/stub"; SSHBIN="$T/sshbin"
mkdir -p "$CRONBIN" "$STUB" "$SSHBIN"
# The watch fixture (SKIP_SSH_WATCH_SRC): stands in for external-watch.sh. It records the env the
# installer's self-test gave it (no paths on the terminal: the installer prints its log line), loads
# the INSTALLED libs as a set and calls fyd_notify (dry unless the self-test were live), writes a log
# line like the real watch, and writes the public status file when watch.env asks for it.
WATCH_STUB="$T/stub-watch.sh"
cat > "$WATCH_STUB" <<'STUBWATCH'
#!/usr/bin/env bash
set -u
here="$(cd "$(dirname "$0")" && pwd -P)"
W="$(dirname "$here")"
mkdir -p "$W/log" "$W/state"
{ echo "live=${FY_LIVE:-unset}"; echo "conf=${FYD_NOTIFY_CONF_DIR:-unset}"; echo "spool=${FYD_NOTIFY_SPOOL_DIR:-unset}"; } > "$W/state/selftest.env"
. "$here/lib/side-effects.sh" || exit 1
[ "$FYD_NOTIFY_LIB_LOADED" = 1 ] || { echo "stub-watch: the notify libs did not load" >&2; exit 1; }
fyd_notify high "stub title" "stub body" || true
result=PASS; [ -e "$W/state/stub-fail" ] && result=FAIL
printf 'fresh=%s p2p=PASS chain=PASS\n' "$result" >> "$W/log/watch.log"
ps="$(sed -n 's/^WATCH_PUBLIC_STATUS=//p' "$W/etc/watch.env" | tail -n 1)"
if [ -n "$ps" ]; then printf '{"schema":2}\n' > "$ps"; chmod 644 "$ps"; fi
exit 0
STUBWATCH
chmod +x "$WATCH_STUB"
WATCH_SRC="$WATCH_STUB"
cat > "$CRONBIN/crontab" <<'EOF'
#!/usr/bin/env bash
# Fake crontab: -u U -l | -u U -r | -u U <file>. FAKE_CRON_MANGLE_ONCE=1 makes
# the FIRST write alter a co-tenant line (a broken cron write), later writes
# (the restore) behave. FAKE_CRON_EDIT_ON_LIST=N: a co-tenant appends a line
# right after the Nth `-l`. FAKE_CRON_LIST_FAIL_FROM=N: the Nth and later `-l`
# fail. =append: the first write gains a stray line instead. =dropblock: the
# first write silently loses our block. =dupblock: it lands twice.
[ "$1" = -u ] || { echo "fake crontab: -u required" >&2; exit 64; }
u="$2"; shift 2
case "$1" in
	-l) echo l >> "$FAKE_CRON_WRITES.lists"; n="$(wc -l < "$FAKE_CRON_WRITES.lists" | tr -d ' ')"
	    if [ -n "${FAKE_CRON_LIST_FAIL_FROM:-}" ] && [ "$n" -ge "$FAKE_CRON_LIST_FAIL_FROM" ]; then
	        echo "crontab: cannot open spool (simulated)" >&2; exit 1
	    fi
	    if [ -e "$FAKE_CRON_STORE" ]; then cat "$FAKE_CRON_STORE"
	    else
	        # FAKE_CRON_LOCALIZED=1: like a crontab that answers in the language of the locale (English only in C).
	        loc="${LC_ALL:-${LANG:-C}}"
	        if [ "${FAKE_CRON_LOCALIZED:-0}" = 1 ] && [ "$loc" != C ] && [ "$loc" != POSIX ]; then echo "$u の crontab はありません" >&2; else echo "no crontab for $u" >&2; fi
	        rc=1
	    fi
	    # A co-tenant edits the crontab right after our Nth read.
	    [ "${FAKE_CRON_EDIT_ON_LIST:-0}" = "$n" ] && echo "# co-tenant edit $n" >> "$FAKE_CRON_STORE"
	    exit "${rc:-0}" ;;
	-r) rm -f "$FAKE_CRON_STORE" ;;
	*)  echo w >> "$FAKE_CRON_WRITES"
	    first=0; [ "$(wc -l < "$FAKE_CRON_WRITES" | tr -d ' ')" = 1 ] && first=1
	    if [ "${FAKE_CRON_MANGLE_ONCE:-0}" = 1 ] && [ "$first" = 1 ]; then
	        sed 's/cotenant-a/cotenant-X/' "$1" > "$FAKE_CRON_STORE"
	    elif [ "${FAKE_CRON_MANGLE_ONCE:-0}" = append ] && [ "$first" = 1 ]; then
	        { cat "$1"; echo "# stray line"; } > "$FAKE_CRON_STORE"
	    elif [ "${FAKE_CRON_MANGLE_ONCE:-0}" = dropblock ] && [ "$first" = 1 ]; then
	        awk '/^# BEGIN metal-fy-external-watch$/{i=1;next} i&&/^# END metal-fy-external-watch$/{i=0;next} !i' "$1" > "$FAKE_CRON_STORE"
	    elif [ "${FAKE_CRON_MANGLE_ONCE:-0}" = dupblock ] && [ "$first" = 1 ]; then
	        { cat "$1"; awk '/^# BEGIN metal-fy-external-watch$/{i=1} i{print} /^# END metal-fy-external-watch$/{i=0}' "$1"; } > "$FAKE_CRON_STORE"
	    else
	        cat "$1" > "$FAKE_CRON_STORE"
	    fi ;;
esac
EOF
# Self-test curl: any call is logged; the self-test is dry, so the log must never appear.
cat > "$STUB/curl" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >> "$T/selftest-curl.log"
printf '%s' '{"jsonrpc":"2.0","id":1,"result":{"validators":[]}}'
EOF
printf '#!/bin/sh\nexit 0\n' > "$STUB/timeout"
printf '#!/bin/sh\nexit 0\n' > "$STUB/flock"
cat > "$SSHBIN/ssh" <<'EOF'
#!/usr/bin/env bash
# Recording ssh stub: argv -> $SSH_LOG (one line per call), stdin -> numbered file.
printf '%s' "$*" | tr '\n' ' ' >> "$SSH_LOG"; printf '\n' >> "$SSH_LOG"
last="${!#}"
n="$(wc -l < "$SSH_LOG" | tr -d ' ')"
if [ "${STUB_SSH_FAIL:-0}" = 1 ]; then
	for a in "$@"; do case "$a" in *@*) echo "ssh: connect to host 198.51.100.7 port 22: Connection refused (${a})" >&2 ;; esac; done
	exit 255
fi
if [ "${STUB_SSH_NOISE:-0}" = 1 ]; then
	echo "Warning: Permanently added '198.51.100.7' (ED25519) to the list of known hosts." >&2
	echo "debug: opuser@203.0.113.57 root@198.51.100.23 via [2001:db8::7]" >&2
	# Literal host names / key path as ssh might echo them (not IP-shaped, so
	# only the literal masks can hide them).
	prev=""; for a in "$@"; do
		[ "$prev" = -i ] && echo "debug: identity file $a" >&2
		[[ "$a" =~ ^[^[:space:]@]+@[^[:space:]@]+$ ]] && echo "debug: connecting to ${a#*@} as ${a%@*}" >&2
		prev="$a"
	done
fi
case "$last" in
	'exit 0') exit 0 ;;
	*) cat > "$SSH_STDIN_DIR/$n"
	   # A remote that (wrongly) echoed the validator host from its stdin.
	   [ "${STUB_SSH_NOISE:-0}" = 1 ] && echo "debug: remote read $(head -n 1 "$SSH_STDIN_DIR/$n")" >&2
	   exit 0 ;;
esac
EOF
chmod +x "$CRONBIN/crontab" "$STUB"/* "$SSHBIN/ssh"

# ---- fixture web host ----------------------------------------------------------
H=""; STORE=""; WRITES=""
fresh_fixture() {
	rm -rf "$T/fx"; mkdir -p "$T/fx/home/bin" "$T/fx/webroot/api"
	H="$T/fx/home"; STORE="$T/fx/crontab.store"; WRITES="$T/fx/crontab.writes"
	chmod 755 "$H"
	printf '#!/bin/bash\n# wrapper fixture\n__fy_root='"'"'%s'"'"'\n' "$T/fx/webroot/api" > "$H/bin/receive-metal-push"
	printf '{"observedAt":"%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$T/fx/webroot/api/validator.json"
	: > "$WRITES"; rm -f "$WRITES.lists" "$T/selftest-curl.log"
}
cotenant_crontab() { # two co-tenant jobs, comments, blank lines, trailing spaces
	printf '# co-tenant project A\nMAILTO=""\n*/10 * * * * /srv/cotenant-a/run.sh  \n\n# co-tenant B\n0 3 * * * /srv/cotenant-b/nightly.sh >/dev/null 2>&1\n' > "$STORE"
}
BEGIN_MARK='# BEGIN metal-fy-external-watch'
END_MARK='# END metal-fy-external-watch'
# The two armed lines (literal $HOME: cron expands it). The flush schedule is the definition table's.
# shellcheck disable=SC2016
CRON_ENV='FY_LIVE=1 FYD_NOTIFY_CONF_DIR=$HOME/metal-fy-watch/etc/notify-relay FYD_NOTIFY_SPOOL_DIR=$HOME/metal-fy-watch/state/notify-spool'
# shellcheck disable=SC2016
WATCH_LINE='*/5 * * * * '"$CRON_ENV"' /bin/bash $HOME/metal-fy-watch/bin/external-watch.sh >>$HOME/metal-fy-watch/log/cron.err 2>&1'
# shellcheck disable=SC2016
FLUSH_LINE="$FYD_NOTIFY_FLUSH_CRON_SCHEDULE $CRON_ENV"' /bin/bash $HOME/metal-fy-watch/bin/notify-flush.sh >>$HOME/metal-fy-watch/log/cron.err 2>&1'
block_lines() { printf '%s\n' "$BEGIN_MARK" "$WATCH_LINE" "$FLUSH_LINE" "$END_MARK"; }
outside() { awk -v b="$BEGIN_MARK" -v e="$END_MARK" 'i==0&&$0==b{i=1;next} i==1&&$0==e{i=0;next} i==0{print}' "$1"; }
nbegin() { grep -cxF "$BEGIN_MARK" "$1" 2>/dev/null || true; }
# files_ok <watch dir>: every route file is in bin/ identical to its source (the watch fixture for external-watch.sh), right mode.
files_ok() {
	local w="$1" rel src want
	for rel in $ROUTE_FILES; do
		src="$REPO/scripts/$rel"; [ "$rel" = external-watch.sh ] && src="$WATCH_SRC"
		case "$rel" in lib/*) want=600 ;; *) want=700 ;; esac
		cmp -s "$src" "$w/bin/$rel" && [ "$(meta "$w/bin/$rel")" = "$want" ] || return 1
	done
	[ "$(meta "$w/bin/lib")" = 700 ]
}

ALL_OUT="$T/all-output"; : > "$ALL_OUT"
OUT=""; RC=0
run() { # run the installer in SKIP_SSH mode
	OUT="$(env SKIP_SSH=1 SKIP_SSH_HOME="$H" SKIP_SSH_WATCH_SRC="$WATCH_STUB" \
		SKIP_SSH_SELFTEST_PATH="$STUB:/usr/bin:/bin:$JQ_DIR" \
		WATCH_ACCOUNT="$ME" VALIDATOR_HOST="$VH" \
		FAKE_CRON_STORE="$STORE" FAKE_CRON_WRITES="$WRITES" \
		PATH="$CRONBIN:$PATH" ${EXTRA_ENV:-} bash "$INSTALLER" "$@" 2>&1 </dev/null)"
	RC=$?
	printf '%s\n' "$OUT" >> "$ALL_OUT"
}
nwrites() { wc -l < "$WRITES" | tr -d ' '; }

# ==============================================================================
# static
# ==============================================================================
REMOTE="$T/remote.sh"
VALIDATOR_HOST="$VH" WEB_HOST=198.51.100.23 bash "$INSTALLER" --print-remote > "$REMOTE" 2>"$T/pr.err"
PR_RC=$?
check "--print-remote exits 0 with no host" '[ "$PR_RC" -eq 0 ] && [ -s "$REMOTE" ]'
check "--print-remote output passes bash -n" 'bash -n "$REMOTE"'
check "--print-remote embeds no host value" '! grep -qF "$VH" "$REMOTE" && ! grep -qF 198.51.100.23 "$REMOTE"'
check "remote carries the exact markers" 'grep -qxF "BEGIN_MARK='"'"'$BEGIN_MARK'"'"'" "$REMOTE" && grep -qxF "END_MARK='"'"'$END_MARK'"'"'" "$REMOTE"'
check "remote arms FY_LIVE (the one live knob), never the old live knob" 'grep -q "FY_LIVE=1" "$REMOTE" && ! grep -qE "WATCH_[L]IVE" "$REMOTE"'
check "SSH_OPTS is hardened (LogLevel, IdentitiesOnly, no agent/forwarding)" \
	'grep -A1 "^SSH_OPTS=(" "$INSTALLER" | tr "\n" " " | grep -qE "BatchMode=yes.*LogLevel=ERROR.*IdentitiesOnly=yes.*ForwardAgent=no.*ClearAllForwardings=yes"'
check "installer never enables xtrace" '! grep -nE "^[^#]*(set -[a-wyz]*x|set -o xtrace|bash -x)" "$INSTALLER"'
check "the installer file has no ntfy or topic word (no place to send there)" '! grep -qiE "ntfy|topic" "$INSTALLER"'
for gone in --copy-topic --notify-relay; do
	run "$gone"
	check "removed flag $gone: exit 2, unknown arg, nothing written" '[ "$RC" -eq 2 ] && printf "%s" "$OUT" | grep -q "unknown arg" && [ ! -e "$H/metal-fy-watch" ]' "rc=$RC"
done

# ==============================================================================
# fresh install onto a crontab with co-tenants
# ==============================================================================
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
run
W="$H/metal-fy-watch"
check "fresh install exits 0" '[ "$RC" -eq 0 ]' "rc=$RC: $(printf '%s' "$OUT" | tail -5)"
check "crontab: exactly one block" '[ "$(nbegin "$STORE")" = 1 ]'
check "crontab: co-tenant lines byte-identical" 'outside "$STORE" | cmp -s - "$T/orig"'
check "crontab: block is exactly markers + the watch line + the flush line, at the end" \
	'tail -n 4 "$STORE" | cmp -s - <(block_lines)'
check "crontab: the block has exactly 2 job lines, both FY_LIVE=1 with both place env" \
	'[ "$(awk -v b="$BEGIN_MARK" -v e="$END_MARK" "\$0==b{i=1;next} \$0==e{i=0} i" "$STORE" | grep -c .)" = 2 ] && [ "$(grep -c "FY_LIVE=1 FYD_NOTIFY_CONF_DIR=" "$STORE")" = 2 ]'
check "crontab: backup taken before the write" 'cmp -s "$T/orig" "$(ls "$W"/backup/crontab.bak-* | head -1)"'
check "bin/ holds the 8 route files, identical to the repo, scripts 700 / lib 600 / lib dir 700" 'files_ok "$W"'
check "bin/ holds nothing else (no notify.sh, no relay delegate)" \
	'[ "$(cd "$W/bin" && find . -type f | LC_ALL=C sort | tr "\n" " ")" = "$(for r in $ROUTE_FILES; do echo "./$r"; done | LC_ALL=C sort | tr "\n" " ")" ]'
check "spool dir state/notify-spool exists, a plain dir, mode $FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST, empty" \
	'[ -d "$W/state/notify-spool" ] && [ ! -L "$W/state/notify-spool" ] && [ "$(meta "$W/state/notify-spool")" = "$FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST" ] && [ -z "$(ls -A "$W/state/notify-spool")" ]'
check "no ntfy / topic word in the output, watch.env or the crontab" \
	'! printf "%s" "$OUT" | grep -qiE "ntfy|topic" && ! grep -qiE "ntfy|topic" "$W/etc/watch.env" "$STORE"'
check "no clipboard step: the output has no clipboard or subscribe text" '! printf "%s" "$OUT" | grep -qiE "clipboard|pbcopy|subscribe|ntfy アプリ"'
check "watch.env: VALIDATOR_HOST" 'grep -qxF "VALIDATOR_HOST=$VH" "$W/etc/watch.env"'
check "watch.env: VALIDATOR_JSON from __fy_root" 'grep -qxF "VALIDATOR_JSON=$T/fx/webroot/api/validator.json" "$W/etc/watch.env"'
check "watch.env: exactly the two keys of a first install" '[ "$(grep -c "^[A-Z_]*=" "$W/etc/watch.env")" = 2 ]'
MODES_OK=1
for d in "" /bin /bin/lib /etc /state /log /backup; do [ "$(meta "$W$d")" = 700 ] || MODES_OK=0; done
[ "$(meta "$W/etc/watch.env")" = 600 ] || MODES_OK=0
check "modes: dirs 700, etc/watch.env 600" '[ "$MODES_OK" = 1 ]'
check "self-test ran and its log line was printed" 'printf "%s" "$OUT" | grep -qE "log: .*fresh=PASS"'
check "self-test is not live and carries the two place env of the cron lines" \
	'[ "$(sed -n 1p "$W/state/selftest.env")" = "live=unset" ] && [ "$(sed -n 2p "$W/state/selftest.env")" = "conf=$W/etc/notify-relay" ] && [ "$(sed -n 3p "$W/state/selftest.env")" = "spool=$W/state/notify-spool" ]'
check "self-test reached fyd_notify through the installed libs, in the dry form" 'printf "%s" "$OUT" | grep -q "watch: DRY: would notify prio=high"'
check "  nothing was sent (the fake curl was never called)" '[ ! -e "$T/selftest-curl.log" ]'
check "  nothing was spooled by the self-test" '[ -z "$(ls -A "$W/state/notify-spool")" ]'

# ---- re-run is a no-op --------------------------------------------------------
cp "$STORE" "$T/after1"; W1="$(nwrites)"
run
check "re-run exits 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "re-run: already up to date" 'printf "%s" "$OUT" | grep -q "already up to date"'
check "re-run: crontab not rewritten" '[ "$(nwrites)" = "$W1" ] && cmp -s "$STORE" "$T/after1"'
check "re-run: every route file unchanged" '[ "$(printf "%s" "$OUT" | grep -c "^bin/.*: unchanged")" = 8 ]'
check "re-run: spool dir kept, says so" 'printf "%s" "$OUT" | grep -q "state/notify-spool: exists" && [ "$(meta "$W/state/notify-spool")" = "$FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST" ]'

# ---- an older install's watch.env: the keys the new watch no longer knows are gone, the other lines keep their bytes
# (the old key names are put together at run time: no old name may stand in this repo as a literal)
OLD_KEY_A="$(printf '%s_%s' NTFY TOPIC_FILE)"; OLD_KEY_B="$(printf '%s_%s' WATCH NOTIFY)"; OLD_KEY_C="$(printf '%s_%s' WATCH LIVE)"
fresh_fixture; cotenant_crontab
run
W="$H/metal-fy-watch"
cp "$W/etc/watch.env" "$T/watch.env.clean"
{ head -n 3 "$T/watch.env.clean"; printf '%s=%s\n' "$OLD_KEY_A" "$W/etc/old-file"; tail -n +4 "$T/watch.env.clean"; printf '%s=1\n%s=1\n' "$OLD_KEY_B" "$OLD_KEY_C"; } > "$T/watch.env.old"
cp "$T/watch.env.old" "$W/etc/watch.env"
run
check "older watch.env with removed keys: install exits 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "  every removed key is gone, every other line is byte-identical to before" \
	'! grep -qE "^($OLD_KEY_A|$OLD_KEY_B|$OLD_KEY_C)=" "$W/etc/watch.env" && cmp -s "$T/watch.env.clean" "$W/etc/watch.env"'
check "  the removed keys are reported by name only (no value)" \
	'printf "%s" "$OUT" | grep -qF "etc/watch.env: update (changed keys: $OLD_KEY_A $OLD_KEY_C $OLD_KEY_B )" && ! printf "%s" "$OUT" | grep -qF "$W/etc/old-file"'
# the order of writing: the config first, then the scripts (the new watch rejects a key it does not know)
fresh_fixture; cotenant_crontab
run
check "fresh install writes etc/watch.env before any script" \
	'[ "$(printf "%s" "$OUT" | grep "^wrote " | head -n 1)" = "wrote etc/watch.env (600)" ]'
fresh_fixture; cotenant_crontab
run
W="$H/metal-fy-watch"
cp "$T/watch.env.old" "$W/etc/watch.env"; printf '# changed\n' >> "$W/bin/external-watch.sh"
run
check "re-install over an older watch.env and a changed script: the config is written before the script" \
	'w="$(printf "%s" "$OUT" | grep "^wrote " | tr "\n" "|")"; case "$w" in "wrote etc/watch.env (600)|wrote bin/external-watch.sh (700)|") true ;; *) false ;; esac' "wrote lines: $(printf "%s" "$OUT" | grep "^wrote " | tr "\n" "|")"

# ---- spool dir refusals: a symlink or a plain file in its place ----------------
fresh_fixture; cotenant_crontab; mkdir -p "$H/metal-fy-watch/state" "$T/fx/elsewhere"
ln -s "$T/fx/elsewhere" "$H/metal-fy-watch/state/notify-spool"
run
check "spool dir is a symlink: exit 5, nothing written through it, crontab untouched" \
	'[ "$RC" -eq 5 ] && [ -z "$(ls -A "$T/fx/elsewhere")" ] && [ "$(nwrites)" = 0 ] && [ ! -e "$H/metal-fy-watch/bin/external-watch.sh" ]' "rc=$RC"
fresh_fixture; cotenant_crontab; mkdir -p "$H/metal-fy-watch/state"; printf 'x\n' > "$H/metal-fy-watch/state/notify-spool"
run
check "spool path is a plain file: exit 5, left as is, crontab untouched" \
	'[ "$RC" -eq 5 ] && [ "$(cat "$H/metal-fy-watch/state/notify-spool")" = x ] && [ "$(nwrites)" = 0 ]' "rc=$RC"
fresh_fixture; cotenant_crontab; mkdir -p "$H/metal-fy-watch/state/notify-spool"; chmod 755 "$H/metal-fy-watch/state/notify-spool"
run
check "spool dir with a loose mode: install sets it to $FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST" \
	'[ "$RC" -eq 0 ] && [ "$(meta "$H/metal-fy-watch/state/notify-spool")" = "$FYD_NOTIFY_SPOOL_DIR_MODE_WEB_HOST" ]' "rc=$RC"

# ---- a source file missing on the Mac side stops before any host is touched -----
# (a copy of the installer in a tree where one lib is absent; everything else is linked to the real files)
fresh_fixture; cotenant_crontab
MT="$T/missing-tree"; rm -rf "$MT"; mkdir -p "$MT/scripts/lib"
cp "$INSTALLER" "$MT/scripts/install-web-host-external-watch.sh"
for rel in $ROUTE_FILES; do
	case "$rel" in lib/notify-spool.sh) continue ;; esac
	mkdir -p "$(dirname "$MT/scripts/$rel")"; ln -s "$REPO/scripts/$rel" "$MT/scripts/$rel"
done
OUT="$(env SKIP_SSH=1 SKIP_SSH_HOME="$H" SKIP_SSH_WATCH_SRC="$WATCH_STUB" WATCH_ACCOUNT="$ME" VALIDATOR_HOST="$VH" \
	FAKE_CRON_STORE="$STORE" FAKE_CRON_WRITES="$WRITES" PATH="$CRONBIN:$PATH" bash "$MT/scripts/install-web-host-external-watch.sh" 2>&1 </dev/null)"; RC=$?
printf '%s\n' "$OUT" >> "$ALL_OUT"
check "one lib missing in the repo: exit 2, names it, nothing created on the web host" \
	'[ "$RC" -eq 2 ] && printf "%s" "$OUT" | grep -q "notify-spool.sh" && [ ! -e "$H/metal-fy-watch" ] && [ "$(nwrites)" = 0 ]' "rc=$RC"

# ---- changed block is replaced in place, not duplicated -------------------------
fresh_fixture
printf '# co-tenant before\n1 1 * * * /srv/cotenant-a/x\n%s\n*/9 * * * * old line\n%s\n# co-tenant after\n2 2 * * * /srv/cotenant-b/y\n' \
	"$BEGIN_MARK" "$END_MARK" > "$STORE"
cp "$STORE" "$T/orig"
run
check "changed block: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "changed block: still exactly one block" '[ "$(nbegin "$STORE")" = 1 ]'
check "changed block: old line gone, new line present" '! grep -qF "old line" "$STORE" && grep -qxF "$WATCH_LINE" "$STORE" && grep -qxF "$FLUSH_LINE" "$STORE"'
check "changed block: lines before/after identical and in place" \
	'outside "$STORE" | cmp -s - <(outside "$T/orig") && [ "$(sed -n 3p "$STORE")" = "$BEGIN_MARK" ] && [ "$(tail -n 1 "$STORE")" = "2 2 * * * /srv/cotenant-b/y" ]'

# ---- no trailing newline --------------------------------------------------------
fresh_fixture
printf '# co-tenant\n5 5 * * * /srv/cotenant-a/z' > "$STORE"
run
check "no trailing newline: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "no trailing newline: co-tenant bytes kept (only the missing newline added)" \
	'outside "$STORE" | cmp -s - <(printf "# co-tenant\n5 5 * * * /srv/cotenant-a/z\n")'

# ---- no crontab at all ----------------------------------------------------------
fresh_fixture
run
check "no crontab: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "no crontab: crontab is exactly the block" 'cmp -s "$STORE" <(block_lines)'
# the "no crontab" answer in the language of the locale (the web host's crontab speaks the locale): still "no crontab", not an unreadable one
fresh_fixture
EXTRA_ENV="FAKE_CRON_LOCALIZED=1 LANG=ja_JP.UTF-8" run
check "no crontab, answered in Japanese: exit 0 (not 9), crontab is exactly the block" '[ "$RC" -eq 0 ] && cmp -s "$STORE" <(block_lines)' "rc=$RC"

# ---- verification failure restores ----------------------------------------------
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
EXTRA_ENV="FAKE_CRON_MANGLE_ONCE=1" run
check "mangled write: exit 7" '[ "$RC" -eq 7 ]' "rc=$RC"
check "mangled write: original crontab restored byte-for-byte" 'cmp -s "$STORE" "$T/orig"'
check "mangled write: failure explained" 'printf "%s" "$OUT" | grep -q "lines outside the markers changed" && printf "%s" "$OUT" | grep -q "byte-identical to the backup"'

fresh_fixture
EXTRA_ENV="FAKE_CRON_MANGLE_ONCE=append" run
check "no crontab before + bad write: exit 7 and the crontab removed again" \
	'[ "$RC" -eq 7 ] && [ ! -e "$STORE" ]' "rc=$RC"

# ---- concurrent co-tenant edit (Fix round 1 #1) ----------------------------------
# -l order on a fresh install: 1 = snapshot (after the self-test), 2 = re-check
# right before the write, 3 = verification read.
fresh_fixture; cotenant_crontab
EXTRA_ENV="FAKE_CRON_EDIT_ON_LIST=1" run
check "co-tenant edit before our write: exit 9" '[ "$RC" -eq 9 ]' "rc=$RC"
check "co-tenant edit before our write: nothing written, their edit kept" \
	'[ "$(nwrites)" = 0 ] && grep -qxF "# co-tenant edit 1" "$STORE" && [ "$(nbegin "$STORE")" = 0 ]'
check "co-tenant edit before our write: operator told to re-run" 'printf "%s" "$OUT" | grep -q "Re-run the installer"'

fresh_fixture; cotenant_crontab
EXTRA_ENV="FAKE_CRON_MANGLE_ONCE=1 FAKE_CRON_EDIT_ON_LIST=3" run
check "co-tenant edit after a bad write: CRITICAL exit 10, no blind restore" \
	'[ "$RC" -eq 10 ] && [ "$(nwrites)" = 1 ] && grep -qxF "# co-tenant edit 3" "$STORE"' "rc=$RC"
check "co-tenant edit after a bad write: backup path given" 'printf "%s" "$OUT" | grep -q "Backup: ~$ME/metal-fy-watch/backup/crontab.bak-"'

# ---- crontab unreadable after our write (Fix round 1 #5) --------------------------
fresh_fixture; cotenant_crontab
EXTRA_ENV="FAKE_CRON_LIST_FAIL_FROM=3" run
check "crontab unreadable after write: CRITICAL exit 10 with backup path" \
	'[ "$RC" -eq 10 ] && printf "%s" "$OUT" | grep -q "CRITICAL (10).*re-read" && printf "%s" "$OUT" | grep -q "Backup: ~$ME/metal-fy-watch/backup/crontab.bak-"' "rc=$RC"
fresh_fixture; cotenant_crontab
EXTRA_ENV="FAKE_CRON_MANGLE_ONCE=1 FAKE_CRON_LIST_FAIL_FROM=4" run
check "crontab unreadable before restore: CRITICAL exit 10" '[ "$RC" -eq 10 ]' "rc=$RC"
fresh_fixture; cotenant_crontab
EXTRA_ENV="FAKE_CRON_MANGLE_ONCE=1 FAKE_CRON_LIST_FAIL_FROM=5" run
check "crontab unreadable after restore: CRITICAL exit 10" '[ "$RC" -eq 10 ]' "rc=$RC"

# ---- planted symlinks (Fix round 1 #4) -------------------------------------------
fresh_fixture; cotenant_crontab; mkdir -p "$T/fx/elsewhere"
ln -s "$T/fx/elsewhere" "$H/metal-fy-watch"
run
check "watch dir is a symlink: exit 5, nothing written through it" \
	'[ "$RC" -eq 5 ] && [ -z "$(ls -A "$T/fx/elsewhere")" ] && [ "$(nwrites)" = 0 ]' "rc=$RC"
fresh_fixture; mkdir -p "$T/fx/elsewhere" "$H/metal-fy-watch"
ln -s "$T/fx/elsewhere" "$H/metal-fy-watch/etc"
run
check "etc/ is a symlink: exit 5, nothing written through it" \
	'[ "$RC" -eq 5 ] && [ -z "$(ls -A "$T/fx/elsewhere")" ]' "rc=$RC"

# ---- malformed markers: nothing written -----------------------------------------
fresh_fixture
printf '%s\n%s\n1 1 * * * /srv/cotenant-a/x\n' "$BEGIN_MARK" "$BEGIN_MARK" > "$STORE"; cp "$STORE" "$T/orig"
run
check "two BEGIN markers: exit 9" '[ "$RC" -eq 9 ]' "rc=$RC"
check "two BEGIN markers: crontab untouched" '[ "$(nwrites)" = 0 ] && cmp -s "$STORE" "$T/orig"'

# ---- dry-run changes nothing ----------------------------------------------------
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
run --dry-run
check "dry-run: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "dry-run: no metal-fy-watch dir created" '[ ! -e "$H/metal-fy-watch" ]'
check "dry-run: lists the 8 route files and the spool dir as new" '[ "$(printf "%s" "$OUT" | grep -c "^bin/.*: new")" = 8 ] && printf "%s" "$OUT" | grep -q "state/notify-spool: new"'
check "dry-run: crontab untouched" '[ "$(nwrites)" = 0 ] && cmp -s "$STORE" "$T/orig"'
check "dry-run: shows the two block lines only (no co-tenant context)" \
	'printf "%s" "$OUT" | grep -qF "+$WATCH_LINE" && printf "%s" "$OUT" | grep -qF "+$FLUSH_LINE" && ! printf "%s" "$OUT" | grep -qF "cotenant-a"'

# ---- api dir detection ----------------------------------------------------------
fresh_fixture
printf "__fy_root='/srv/other/api'\n" >> "$H/bin/receive-metal-push"
run
check "two __fy_root dirs: exit 6, nothing written" '[ "$RC" -eq 6 ] && [ "$(nwrites)" = 0 ]' "rc=$RC"
mkdir -p "$T/fx/alt/api"
EXTRA_ENV="FY_WEB_API_DIR=$T/fx/alt/api" run
check "FY_WEB_API_DIR override wins" '[ "$RC" -eq 0 ] && grep -qxF "VALIDATOR_JSON=$T/fx/alt/api/validator.json" "$H/metal-fy-watch/etc/watch.env"' "rc=$RC"
fresh_fixture; rm "$H/bin/receive-metal-push"
run
check "no push wrapper and no override: exit 6" '[ "$RC" -eq 6 ]' "rc=$RC"

# ---- self-test failure blocks arming --------------------------------------------
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
printf '#!/usr/bin/env bash\necho "[external-watch] config error: x" >&2\nexit 1\n' > "$T/bad-watch.sh"
EXTRA_ENV="SKIP_SSH_WATCH_SRC=$T/bad-watch.sh" run
check "self-test rc!=0: installer exits 8" '[ "$RC" -eq 8 ]' "rc=$RC"
check "self-test rc!=0: surfaced clearly" 'printf "%s" "$OUT" | grep -q "watch self-test failed: rc=1"'
check "self-test rc!=0: crontab not armed" '[ "$(nwrites)" = 0 ] && cmp -s "$STORE" "$T/orig"'
check "crontab is read only after the self-test (minimal race window)" '[ ! -e "$WRITES.lists" ]'

# ---- uninstall ------------------------------------------------------------------
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
run
run --uninstall --dry-run
check "uninstall dry-run: nothing removed" '[ "$RC" -eq 0 ] && [ -d "$H/metal-fy-watch" ] && [ "$(nbegin "$STORE")" = 1 ]' "rc=$RC"
run --uninstall
check "uninstall: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "uninstall: crontab back to exactly the co-tenant lines" 'cmp -s "$STORE" "$T/orig"'
check "uninstall: metal-fy-watch removed" '[ ! -e "$H/metal-fy-watch" ]'
check "uninstall: crontab backup kept in the home (600)" \
	'b="$(ls "$H"/metal-fy-watch-crontab.bak-* 2>/dev/null | head -1)"; [ -n "$b" ] && [ "$(meta "$b")" = 600 ] && [ "$(nbegin "$b")" = 1 ]'
run --uninstall
check "uninstall again: no-op" '[ "$RC" -eq 0 ] && printf "%s" "$OUT" | grep -q "no metal-fy-external-watch block" && cmp -s "$STORE" "$T/orig"'

# ---- uninstall keeps only the newest 3 of its own crontab backups (F6) ----------
fresh_fixture; cotenant_crontab
for ts in 20250101-000001 20250101-000002 20250101-000003 20250101-000004; do printf 'old\n' > "$H/metal-fy-watch-crontab.bak-$ts"; done
printf 'keep\n' > "$H/metal-fy-watch-crontab.bak-0notes"; printf 'keep\n' > "$H/other.bak-20200101-000000"
printf 'precious\n' > "$T/outside-f6"; ln -s "$T/outside-f6" "$H/metal-fy-watch-crontab.bak-20000101-000000"
run; run --uninstall
check "uninstall prune: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "uninstall prune: the 2 oldest of 5 own backups removed" \
	'[ ! -e "$H/metal-fy-watch-crontab.bak-20250101-000001" ] && [ ! -e "$H/metal-fy-watch-crontab.bak-20250101-000002" ]'
check "uninstall prune: newest 3 kept (2 old + this uninstall's)" \
	'[ -f "$H/metal-fy-watch-crontab.bak-20250101-000003" ] && [ -f "$H/metal-fy-watch-crontab.bak-20250101-000004" ] && new_bak="$(ls "$H" | grep -E "^metal-fy-watch-crontab\.bak-[0-9]{8}-[0-9]{6}\$" | grep -vE "^metal-fy-watch-crontab\.bak-(20250101-00000[1-4]|20000101-000000)\$")" && [ "$(nbegin "$H/$new_bak")" = 1 ]'
check "uninstall prune: other names in the home untouched" \
	'[ "$(cat "$H/metal-fy-watch-crontab.bak-0notes")" = keep ] && [ "$(cat "$H/other.bak-20200101-000000")" = keep ]'
check "uninstall prune: a symlink of that name (oldest) is neither removed nor followed" \
	'[ -L "$H/metal-fy-watch-crontab.bak-20000101-000000" ] && [ "$(cat "$T/outside-f6")" = precious ]'

# ---- local preconditions --------------------------------------------------------
fresh_fixture
EXTRA_ENV="WATCH_ACCOUNT=Bad;name" run
check "malformed WATCH_ACCOUNT: exit 2" '[ "$RC" -eq 2 ]' "rc=$RC"
EXTRA_ENV="WATCH_ACCOUNT=" run
check "unset WATCH_ACCOUNT: exit 2 (no built-in default account)" '[ "$RC" -eq 2 ] && printf "%s" "$OUT" | grep -q "WATCH_ACCOUNT required"' "rc=$RC"
EXTRA_ENV="VALIDATOR_HOST=bad;host" run
check "malformed VALIDATOR_HOST: exit 2" '[ "$RC" -eq 2 ]' "rc=$RC"

# ---- the self-test never runs LIVE (B3 / I8) -----------------------------------
# The fixture watch records FY_LIVE as the self-test gave it and calls fyd_notify through the installed libs.
# A LIVE self-test would put (or spool) a real notice; a dry one only says so. The cron lines DO carry FY_LIVE=1.
fresh_fixture; cotenant_crontab
mkdir -p "$H/metal-fy-watch/state"; : > "$H/metal-fy-watch/state/stub-fail"
run
check "self-test with a FAILing check: install still exits 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "  the self-test did not get FY_LIVE (dry), though the armed lines carry FY_LIVE=1" \
	'[ "$(sed -n 1p "$H/metal-fy-watch/state/selftest.env")" = "live=unset" ] && grep -qF "FY_LIVE=1" "$STORE"'
check "  fyd_notify ran in its dry form: DRY line, no curl, nothing spooled" \
	'printf "%s" "$OUT" | grep -q "watch: DRY: would notify prio=high" && [ ! -e "$T/selftest-curl.log" ] && [ -z "$(ls -A "$H/metal-fy-watch/state/notify-spool")" ]'
check "  a FAILing self-test check is flagged to the operator" 'printf "%s" "$OUT" | grep -q "WARNING: a check FAILed in the self-test"'
# A self-test that itself fails (here: a watch that cannot load the installed libs) blocks the arming.
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
printf '#!/usr/bin/env bash\n. "$(dirname "$0")/lib/does-not-exist.sh" || exit 1\n' > "$T/nolib-watch.sh"
EXTRA_ENV="SKIP_SSH_WATCH_SRC=$T/nolib-watch.sh" run
check "a watch that cannot load its libs: exit 8, crontab not armed" '[ "$RC" -eq 8 ] && [ "$(nwrites)" = 0 ] && cmp -s "$STORE" "$T/orig"' "rc=$RC"

# ---- self-test output: control characters never reach the terminal ----------
fresh_fixture
printf '#!/usr/bin/env bash\nprintf "evil \\033]0;x\\007 \\033[2J end\\n" >&2\nexit 0\n' > "$T/esc-watch.sh"
EXTRA_ENV="SKIP_SSH_WATCH_SRC=$T/esc-watch.sh" run
check "escape sequences from the account are stripped" \
	'[ "$RC" -eq 0 ] && printf "%s" "$OUT" | grep -q "watch: evil" && ! printf "%s" "$OUT" | LC_ALL=C grep -q "$(printf "\033")"' "rc=$RC"

# ---- post-write verification: block must be present exactly once (I26) ------
for mode in dropblock dupblock; do
	fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
	EXTRA_ENV="FAKE_CRON_MANGLE_ONCE=$mode" run
	check "write that ${mode%block}s the block: exit 7" '[ "$RC" -eq 7 ]' "rc=$RC"
	check "  original crontab restored byte-for-byte" 'cmp -s "$STORE" "$T/orig"'
	check "  reason given" 'printf "%s" "$OUT" | grep -q "block not present exactly once as intended"'
done

# ---- bin/ symlink refused (I13) ------------------------------------------------
fresh_fixture; mkdir -p "$T/fx/elsewhere" "$H/metal-fy-watch"
ln -s "$T/fx/elsewhere" "$H/metal-fy-watch/bin"
run
check "bin/ is a symlink: exit 5, nothing written through it" \
	'[ "$RC" -eq 5 ] && [ -z "$(ls -A "$T/fx/elsewhere")" ] && [ "$(nwrites)" = 0 ]' "rc=$RC"

# ---- malformed markers (I15) ---------------------------------------------------
for layout in begin-only end-only end-first; do
	fresh_fixture
	case "$layout" in
		begin-only) printf '1 1 * * * /srv/cotenant-a/x\n%s\n' "$BEGIN_MARK" > "$STORE" ;;
		end-only)   printf '1 1 * * * /srv/cotenant-a/x\n%s\n' "$END_MARK" > "$STORE" ;;
		end-first)  printf '%s\n1 1 * * * /srv/cotenant-a/x\n%s\n' "$END_MARK" "$BEGIN_MARK" > "$STORE" ;;
	esac
	cp "$STORE" "$T/orig"
	run
	check "markers $layout: exit 9, crontab untouched" '[ "$RC" -eq 9 ] && [ "$(nwrites)" = 0 ] && cmp -s "$STORE" "$T/orig"' "rc=$RC"
done

# ---- overwritten files are backed up first (I17) --------------------------------
fresh_fixture; cotenant_crontab
run
cp "$H/metal-fy-watch/bin/external-watch.sh" "$T/watch.old"
{ cat "$WATCH_SRC"; echo "# changed for the backup test"; } > "$T/watch.new"
EXTRA_ENV="SKIP_SSH_WATCH_SRC=$T/watch.new" run
BAK="$(find "$H/metal-fy-watch/backup" -name "external-watch.sh.bak-*" 2>/dev/null | head -1)"
check "changed bin file: re-install exits 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "  old bytes backed up, mode 600" '[ -n "$BAK" ] && cmp -s "$BAK" "$T/watch.old" && [ "$(meta "$BAK")" = 600 ]'
check "  new bytes installed" 'cmp -s "$T/watch.new" "$H/metal-fy-watch/bin/external-watch.sh"'

# ---- changed watch.env: key names only, never values (I31) ----------------------
fresh_fixture; cotenant_crontab
HN_OLD="val-old-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n').example.test"
HN_NEW="val-new-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n').example.test"
EXTRA_ENV="VALIDATOR_HOST=$HN_OLD" run
EXTRA_ENV="VALIDATOR_HOST=$HN_NEW" run
check "changed VALIDATOR_HOST: exit 0, only the key name shown" \
	'[ "$RC" -eq 0 ] && printf "%s" "$OUT" | grep -q "etc/watch.env: update (changed keys: VALIDATOR_HOST )"' "rc=$RC"
check "  neither the old nor the new value printed" '! printf "%s" "$OUT" | grep -qF "$HN_OLD" && ! printf "%s" "$OUT" | grep -qF "$HN_NEW"'
check "  new value written" 'grep -qxF "VALIDATOR_HOST=$HN_NEW" "$H/metal-fy-watch/etc/watch.env"'

# ---- WATCH_PUBLIC_STATUS: public status file for the phone page ------------------
fresh_fixture; cotenant_crontab
PUB="$T/fx/webroot/api/watch-status.json"
WENV="$H/metal-fy-watch/etc/watch.env"
run
check "status: first install without the env: key absent (disabled), says so" \
	'[ "$RC" -eq 0 ] && ! grep -q "^WATCH_PUBLIC_STATUS=" "$WENV" && printf "%s" "$OUT" | grep -q "public status: disabled"' "rc=$RC"
check "  and the self-test published nothing" '[ ! -e "$PUB" ]'
EXTRA_ENV="WATCH_PUBLIC_STATUS=auto" run --dry-run
check "status: auto --dry-run shows enabled + the changed key name, writes nothing" \
	'[ "$RC" -eq 0 ] && printf "%s" "$OUT" | grep -q "public status: enabled — watch-status.json in the api dir of validator.json (auto)" && printf "%s" "$OUT" | grep -q "etc/watch.env: update (changed keys: WATCH_PUBLIC_STATUS )" && ! grep -q "^WATCH_PUBLIC_STATUS=" "$WENV" && [ ! -e "$PUB" ]' "rc=$RC"
EXTRA_ENV="WATCH_PUBLIC_STATUS=auto" run
check "status: auto writes the api dir of validator.json" '[ "$RC" -eq 0 ] && grep -qxF "WATCH_PUBLIC_STATUS=$PUB" "$WENV"' "rc=$RC"
check "  the self-test run published it (schema 2, mode 644)" '[ "$(jq -r .schema "$PUB" 2>/dev/null)" = 2 ] && [ "$(meta "$PUB")" = 644 ]'
check "  the path is not printed" '! printf "%s" "$OUT" | grep -qF "$PUB"'
run
check "status: re-install without the env keeps it" '[ "$RC" -eq 0 ] && grep -qxF "WATCH_PUBLIC_STATUS=$PUB" "$WENV" && printf "%s" "$OUT" | grep -q "kept from the installed watch.env"' "rc=$RC"
mkdir -p "$T/fx/other"
EXTRA_ENV="WATCH_PUBLIC_STATUS=$T/fx/other/s.json" run
check "status: explicit absolute path is written" '[ "$RC" -eq 0 ] && grep -qxF "WATCH_PUBLIC_STATUS=$T/fx/other/s.json" "$WENV"' "rc=$RC"
EXTRA_ENV="WATCH_PUBLIC_STATUS=off" run
check "status: off removes the key" '[ "$RC" -eq 0 ] && ! grep -q "^WATCH_PUBLIC_STATUS=" "$WENV"' "rc=$RC"
cp "$WENV" "$T/wenv.before"
for badv in relative.json /x/../y.json /x/y.txt '/x/a;b.json'; do
	EXTRA_ENV="WATCH_PUBLIC_STATUS=$badv" run
	check "status: malformed value '$badv' refused locally (exit 2), watch.env untouched" '[ "$RC" -eq 2 ] && cmp -s "$WENV" "$T/wenv.before"' "rc=$RC"
done
EXTRA_ENV="WATCH_PUBLIC_STATUS=$T/fx/nodir/watch-status.json" run
check "status: directory missing on the host: exit 6, watch.env untouched" '[ "$RC" -eq 6 ] && cmp -s "$WENV" "$T/wenv.before"' "rc=$RC"

# ---- layout verification fails loudly (I27) -------------------------------------
# chmod leaves installed files world-readable (644) as a broken filesystem
# might; the verifier must refuse with exit 11 before arming the crontab.
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
BADCHMOD="$T/badchmod"; mkdir -p "$BADCHMOD"
REAL_CHMOD="$(command -v chmod)"
cat > "$BADCHMOD/chmod" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do case "\$a" in */.inst.*) exec "$REAL_CHMOD" 644 "\$a" ;; esac; done
exec "$REAL_CHMOD" "\$@"
EOF
chmod +x "$BADCHMOD/chmod"
OUT="$(env SKIP_SSH=1 SKIP_SSH_HOME="$H" SKIP_SSH_WATCH_SRC="$WATCH_STUB" SKIP_SSH_SELFTEST_PATH="$STUB:/usr/bin:/bin:$JQ_DIR" \
	WATCH_ACCOUNT="$ME" VALIDATOR_HOST="$VH" FAKE_CRON_STORE="$STORE" FAKE_CRON_WRITES="$WRITES" \
	PATH="$BADCHMOD:$CRONBIN:$PATH" bash "$INSTALLER" 2>&1 </dev/null)"; RC=$?
printf '%s\n' "$OUT" >> "$ALL_OUT"
check "files left 644: exit 11" '[ "$RC" -eq 11 ]' "rc=$RC"
check "  names the bad entries (watch.env, a script, a lib), crontab not armed" \
	'printf "%s" "$OUT" | grep -q "BAD etc/watch.env" && printf "%s" "$OUT" | grep -q "BAD bin/notify-flush.sh" && printf "%s" "$OUT" | grep -q "BAD bin/lib/notify-send.sh" && [ "$(nwrites)" = 0 ] && cmp -s "$STORE" "$T/orig"'

# ---- the remote half itself never prints the host (the Mac-side mask is only
# a second layer, so it is bypassed here by running the printed remote raw) ----
fresh_fixture; cotenant_crontab
{ printf '%s\n' "$VH"; for rel in $ROUTE_FILES; do src="$REPO/scripts/$rel"; [ "$rel" = external-watch.sh ] && src="$WATCH_SRC"; base64 < "$src" | tr -d '\n'; echo; done; } \
	| FAKE_CRON_STORE="$STORE" FAKE_CRON_WRITES="$WRITES" PATH="$CRONBIN:$PATH" \
	bash "$REMOTE" install 0 "$ME" "" "$H" "$STUB:/usr/bin:/bin:$JQ_DIR" "" "$ROUTE_FILES" > "$T/raw.out" 2>&1
RAW_RC=$?
check "raw remote install: exit 0" '[ "$RAW_RC" -eq 0 ]' "rc=$RAW_RC: $(tail -3 "$T/raw.out")"
check "raw remote output (unmasked) has no validator host and no ntfy / topic word" \
	'! grep -qF "$VH" "$T/raw.out" && ! grep -qiE "ntfy|topic" "$T/raw.out"'
check "raw remote output names no on-host absolute path" '! grep -qF "$T/fx" "$T/raw.out"'

# ==============================================================================
# real mode against a recording ssh stub: argv / stdin discipline
# ==============================================================================
printf 'dummy\n' > "$T/key"
SSH_LOG="$T/ssh.log"; SSH_STDIN_DIR="$T/sshin"; mkdir -p "$SSH_STDIN_DIR"
WH=198.51.100.23
real() {
	: > "$SSH_LOG"; rm -f "$SSH_STDIN_DIR"/*
	OUT="$(env PATH="$SSHBIN:$PATH" SSH_LOG="$SSH_LOG" SSH_STDIN_DIR="$SSH_STDIN_DIR" \
		WATCH_ACCOUNT=webacct WEB_HOST="$WH" WEB_HOST_KEY="$T/key" VALIDATOR_HOST="$VH" ${EXTRA_ENV:-} \
		bash "$INSTALLER" "$@" 2>&1 </dev/null)"
	RC=$?
	printf '%s\n' "$OUT" >> "$ALL_OUT"
}
real
check "real mode (stub ssh): exit 0" '[ "$RC" -eq 0 ]' "rc=$RC: $OUT"
check "real mode: every ssh call goes to the web host, none to the validator host" \
	'[ "$(grep -c . "$SSH_LOG")" = 2 ] && [ "$(grep -c -- "root@$WH " "$SSH_LOG")" = "$(grep -c . "$SSH_LOG")" ] && ! grep -qF -- "@$VH" "$SSH_LOG"'
check "real mode: the install is ONE session after the pre-check (no topic step, no copy step)" '[ "$(grep -c "_ .install. " "$SSH_LOG")" = 1 ]'
check "real mode: validator host never in any ssh argv" '! grep -qF "$VH" "$SSH_LOG"'
check "real mode: every ssh call is BatchMode with the web host key" '! grep -v -- "-o BatchMode=yes" "$SSH_LOG" | grep -q . && ! grep -v -- "-i $T/key" "$SSH_LOG" | grep -q .'
check "real mode: validator host travelled on stdin line 1, then one base64 line per route file" \
	'f="$(ls "$SSH_STDIN_DIR"/* | tail -1)"; [ "$(sed -n 1p "$f")" = "$VH" ] && [ "$(grep -c . "$f")" = 9 ]'
check "real mode: the file list travels in argv (names only), the file bodies on stdin" \
	'grep -qF "lib/notify-send.sh" "$SSH_LOG" && ! grep -qF "#!/" "$SSH_LOG"'
EXTRA_ENV="VALIDATOR_SSH_USER=opuser VALIDATOR_SSH_KEY=$T/key" real
check "validator ssh variables are never used: still no validator ssh" \
	'[ "$RC" -eq 0 ] && ! grep -qE -- "opuser@|@$VH" "$SSH_LOG"' "rc=$RC"
check "real mode: every ssh call carries the hardening options" \
	'! grep -vE -- "-o LogLevel=ERROR.*-o IdentitiesOnly=yes -o ForwardAgent=no -o ClearAllForwardings=yes" "$SSH_LOG" | grep -q .'
EXTRA_ENV="STUB_SSH_NOISE=1" real
check "noisy ssh: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "noisy ssh: resolved IP, user@host and IPv6 never reach the output" \
	'! printf "%s" "$OUT" | grep -qE "198\.51\.100\.7|203\.0\.113\.57|198\.51\.100\.23|root@|2001:db8" && printf "%s" "$OUT" | grep -qF "[<ip>]"' "$OUT"
# Name-style hosts and the key path: only the literal masks can hide them.
HN_WEB="web-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n').example.test"
HN_VAL="val-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n').example.test"
: > "$SSH_LOG"; rm -f "$SSH_STDIN_DIR"/*
OUT="$(env PATH="$SSHBIN:$PATH" SSH_LOG="$SSH_LOG" SSH_STDIN_DIR="$SSH_STDIN_DIR" \
	STUB_SSH_NOISE=1 WATCH_ACCOUNT=webacct WEB_HOST="$HN_WEB" WEB_HOST_KEY="$T/key" VALIDATOR_HOST="$HN_VAL" \
	bash "$INSTALLER" 2>&1 </dev/null)"; RC=$?
printf '%s\n' "$OUT" >> "$ALL_OUT"
check "noisy ssh, name-style hosts: exit 0" '[ "$RC" -eq 0 ]' "rc=$RC"
check "  web host name masked" '! printf "%s" "$OUT" | grep -qF "$HN_WEB" && printf "%s" "$OUT" | grep -qF "connecting to <web host>"'
check "  validator host name masked" '! printf "%s" "$OUT" | grep -qF "$HN_VAL" && printf "%s" "$OUT" | grep -qF "remote read <validator host>"'
check "  key path masked" '! printf "%s" "$OUT" | grep -qF "$T/key" && printf "%s" "$OUT" | grep -qF "identity file <ssh key>"' "leak=$(printf "%s" "$OUT" | grep -cF "$T/key") ids=$(printf "%s" "$OUT" | grep -c "identity file")"
EXTRA_ENV="STUB_SSH_FAIL=1" real
check "real mode: pre-check failure exits 3" '[ "$RC" -eq 3 ]' "rc=$RC"
check "real mode: pre-check prints a generic error, never ssh's own text" \
	'printf "%s" "$OUT" | grep -qF "<web host> (ssh rc=255)" && ! printf "%s" "$OUT" | grep -qE "Connection refused|198\.51\.100\.(7|23)|opuser"'
EXTRA_ENV="WEB_HOST_KEY=" real
check "real mode: WEB_HOST_KEY required, no ssh attempted" '[ "$RC" -eq 2 ] && [ ! -s "$SSH_LOG" ]' "rc=$RC"
real --uninstall --dry-run
check "real mode: uninstall needs no validator ssh" '[ "$RC" -eq 0 ] && ! grep -qF -- "@$VH" "$SSH_LOG"' "rc=$RC"
check "static: the installer has no validator-side ssh at all" \
	'! grep -nE "VALIDATOR_SSH_KEY\"|VALIDATOR_SSH_USER\}@|validator_run|@\\$\\{?VALIDATOR_HOST" "$INSTALLER"'

# ==============================================================================
# the relay secrets (--relay-secrets): the token and URL of the single notify route
# ==============================================================================
CHOWN_LOG="$T/chown.log"
# Fake chown (a non-root test user cannot chown to 0): logs its argv. FAKE_CHOWN_SWAP=dir|file: on its FIRST call
# the site swaps etc/notify-relay (or token in it) for a symlink to FAKE_SWAP_TARGET. A path argument (not /dev/fd/N)
# is then "followed" like a real chown without -h would be: the object it reaches gets mode 666 as the damage marker.
cat > "$CRONBIN/chown" <<FAKECHOWN
#!/bin/sh
printf '%s\\n' "\$*" >> "$CHOWN_LOG"
if [ -n "\${FAKE_CHOWN_SWAP:-}" ] && [ ! -e "$T/swap.done" ]; then
	: > "$T/swap.done"
	case "\$FAKE_CHOWN_SWAP" in
		dir)  mv "\$FAKE_SWAP_RD" "\$FAKE_SWAP_RD.moved"; ln -s "\$FAKE_SWAP_TARGET" "\$FAKE_SWAP_RD" ;;
		file) rm -f "\$FAKE_SWAP_RD/token"; ln -s "\$FAKE_SWAP_TARGET" "\$FAKE_SWAP_RD/token" ;;
	esac
fi
last=""; for a in "\$@"; do last="\$a"; done
case "\$last" in
	/dev/fd/*) ;;
	*) case " \$* " in *" -h "*) ;; *) chmod 0666 "\$last" 2>/dev/null ;; esac ;;
esac
exit 0
FAKECHOWN
chmod +x "$CRONBIN/chown"
# Fake stat: the real one, with three test hooks.
#  FAKE_STAT_GNU=1: answers the GNU form (-c FORMAT, optional -L) like the web host's stat, whatever the real stat is,
#    and speaks the language of the locale: %F is "regular file"/"directory" only in C (LC_ALL, else LANG), else Japanese.
#    The -f form is refused (GNU -f means "file system"). Without it the Mac's BSD stat answers, which cannot show a locale.
#  FAKE_STAT_SWAP_PATH (once): the site swaps that path for a symlink to FAKE_SWAP_TARGET right after the look:
#    the swap lands between root's look at the path and root's open of it.
#  FAKE_STAT_ROOT_GROUP_PATH: a group question (%g) about that path is answered 0 (root), to try the refusal.
cat > "$CRONBIN/stat" <<FAKESTAT
#!/bin/bash
gnu_stat() {
	local pre=() fmt="" target="" loc out
	while [ \$# -gt 0 ]; do
		case "\$1" in -L) pre+=(-L) ;; -c) fmt="\$2"; shift ;; -f) return 1 ;; *) target="\$1" ;; esac
		shift
	done
	[ -n "\$fmt" ] || return 1
	# a GNU real stat (the CI) answers -c itself; the Mac's BSD stat is asked in its own form
	out="\$(/usr/bin/stat "\${pre[@]}" -c "\$fmt" "\$target" 2>/dev/null)" || {
		fmt="\${fmt//%F/%HT}"; fmt="\${fmt//%h/%l}"; fmt="\${fmt//%a/%Lp}"
		out="\$(/usr/bin/stat "\${pre[@]}" -f "\$fmt" "\$target")" || return 1
	}
	out="\${out//Regular File/regular file}"; out="\${out//Directory/directory}"
	loc="\${LC_ALL:-\${LANG:-C}}"
	if [ "\$loc" != C ] && [ "\$loc" != POSIX ]; then
		out="\${out//regular file/通常ファイル}"; out="\${out//directory/ディレクトリ}"
	fi
	printf '%s\\n' "\$out"
}
if [ -n "\${FAKE_STAT_ROOT_GROUP_PATH:-}" ] && [ "\${!#}" = "\$FAKE_STAT_ROOT_GROUP_PATH" ]; then
	case " \$* " in *'%g'*) echo 0; exit 0 ;; esac
fi
if [ -n "\${FAKE_STAT_GNU:-}" ]; then gnu_stat "\$@"; rc=\$?; else /usr/bin/stat "\$@"; rc=\$?; fi
if [ -n "\${FAKE_STAT_SWAP_PATH:-}" ] && [ "\${!#}" = "\$FAKE_STAT_SWAP_PATH" ] && [ ! -e "$T/statswap.done" ]; then
	: > "$T/statswap.done"; rm -rf "\$FAKE_STAT_SWAP_PATH"
	if [ "\$FAKE_SWAP_TARGET" = MKFIFO ]; then mkfifo "\$FAKE_STAT_SWAP_PATH"; else ln -s "\$FAKE_SWAP_TARGET" "\$FAKE_STAT_SWAP_PATH"; fi
fi
exit \$rc
FAKESTAT
chmod +x "$CRONBIN/stat"

fresh_fixture; cotenant_crontab
RS_TOKEN="$T/rs-token"; RS_URL="$T/rs-url"
LC_ALL=C tr -dc 'A-Za-z0-9_-' < /dev/urandom | head -c 43 > "$RS_TOKEN"
printf 'https://ops.example.invalid/notify-relay/put\n' > "$RS_URL"
RS_ENV="RELAY_TOKEN_FILE=$RS_TOKEN RELAY_URL_FILE=$RS_URL"
W="$H/metal-fy-watch"
RD="$W/etc/notify-relay"
TOKEN_NAME="$FYD_NOTIFY_TOKEN_FILE_NAME"; URL_NAME="$FYD_NOTIFY_URL_FILE_NAME"
EXTRA_ENV="$RS_ENV" run --relay-secrets
check "relay-secrets before the install: exit 5 (no watch dir), nothing created" '[ "$RC" -eq 5 ] && [ ! -e "$W" ]' "rc=$RC"
run
check "setup: the install passes" '[ "$RC" -eq 0 ]' "rc=$RC"
cp "$STORE" "$T/after-install"
WATCH_GID="$(gid_of "$W")"
# A second group of this user: the HOME gets it, so "the group of the watch dir" is told apart from "the group of the home".
ALT_GID=""
for g in $(id -G); do if [ "$g" != "$WATCH_GID" ] && [ "$g" != 0 ]; then ALT_GID="$g"; break; fi; done
GROUP_DISCRIMINATES=0
if [ -n "$ALT_GID" ] && chgrp "$ALT_GID" "$H" 2>/dev/null; then GROUP_DISCRIMINATES=1; fi
[ "$GROUP_DISCRIMINATES" = 1 ] || echo "SKIP-NOTE: this user has no second group — the watch-dir-group check cannot tell the group of the home apart"
EXTRA_ENV="$RS_ENV" run --relay-secrets --dry-run
check "relay-secrets dry-run: nothing written" '[ "$RC" -eq 0 ] && [ ! -e "$RD" ]' "rc=$RC"
run --relay-secrets
check "relay-secrets without the file variables: exit 2" '[ "$RC" -eq 2 ] && [ ! -e "$RD" ]' "rc=$RC"
EXTRA_ENV="$RS_ENV FAKE_STAT_ROOT_GROUP_PATH=$W" run --relay-secrets
check "relay-secrets with the watch dir in group 0: exit 5, nothing written" '[ "$RC" -eq 5 ] && [ ! -e "$RD" ]' "rc=$RC"
: > "$CHOWN_LOG"
EXTRA_ENV="$RS_ENV" run --relay-secrets
check "relay-secrets exits 0" '[ "$RC" -eq 0 ]' "rc=$RC: $(printf '%s' "$OUT" | tail -5)"
check "relay-secrets: dir $FYD_NOTIFY_CONF_DIR_MODE, token and url $FYD_NOTIFY_CONF_FILE_MODE with the right content" \
	'[ "$(meta "$RD")" = "$FYD_NOTIFY_CONF_DIR_MODE" ] && [ "$(meta "$RD/$TOKEN_NAME")" = "$FYD_NOTIFY_CONF_FILE_MODE" ] && [ "$(meta "$RD/$URL_NAME")" = "$FYD_NOTIFY_CONF_FILE_MODE" ] && [ "$(cat "$RD/$TOKEN_NAME")" = "$(cat "$RS_TOKEN")" ] && [ "$(cat "$RD/$URL_NAME")" = "$(cat "$RS_URL")" ]'
check "relay-secrets: owner 0 and the WATCH DIR's group given to dir, token, url (through open descriptors)" \
	'[ "$(grep -c "^0:$WATCH_GID /dev/fd/" "$CHOWN_LOG")" = 3 ]' "log=$(sed 's#/dev/fd/[0-9]#fd#' "$CHOWN_LOG" | tr '\n' ' ') want=$WATCH_GID"
check "relay-secrets: output never shows the token or the URL" '! printf "%s" "$OUT" | grep -qF "$(cat "$RS_TOKEN")" && ! printf "%s" "$OUT" | grep -qF "ops.example.invalid"'
check "relay-secrets: nothing but token and url left in the dir" '[ "$(ls -A "$RD" | tr "\n" " ")" = "$TOKEN_NAME $URL_NAME " ]'
check "relay-secrets: the rest of the watch dir untouched (crontab, bin, spool)" 'cmp -s "$STORE" "$T/after-install" && files_ok "$W" && [ -z "$(ls -A "$W/state/notify-spool")" ]'
# a stat that speaks the language of the locale (the web host's does: %F is the Japanese word unless LC_ALL=C)
check "fake stat (GNU form, ja locale) answers in Japanese when LC_ALL is not C" \
	'[ "$(env LANG=ja_JP.UTF-8 FAKE_STAT_GNU=1 "$CRONBIN/stat" -c %F "$W")" = ディレクトリ ] && [ "$(env LANG=ja_JP.UTF-8 FAKE_STAT_GNU=1 "$CRONBIN/stat" -c %F "$RD/$TOKEN_NAME")" = 通常ファイル ]'
check "fake stat (GNU form, ja locale) answers in English with LC_ALL=C" \
	'[ "$(env LANG=ja_JP.UTF-8 LC_ALL=C FAKE_STAT_GNU=1 "$CRONBIN/stat" -c %F "$W")" = directory ] && [ "$(env LANG=ja_JP.UTF-8 LC_ALL=C FAKE_STAT_GNU=1 "$CRONBIN/stat" -c %F "$RD/$TOKEN_NAME")" = "regular file" ]'
rm -rf "$RD"
: > "$CHOWN_LOG"
EXTRA_ENV="$RS_ENV FAKE_STAT_GNU=1 LANG=ja_JP.UTF-8" run --relay-secrets
check "relay-secrets on a host whose stat speaks Japanese (GNU form): exit 0, not 11" '[ "$RC" -eq 0 ] && [ "$(grep -c "^0:$WATCH_GID /dev/fd/" "$CHOWN_LOG")" = 3 ]' "rc=$RC: $(printf '%s' "$OUT" | tail -3)"
# the state a stopped run leaves (dir and files as the site account made them, before any chown): run again over it
printf 'second-token-value-for-the-rerun-1234567890\n' > "$T/rs-token2"
EXTRA_ENV="RELAY_TOKEN_FILE=$T/rs-token2 RELAY_URL_FILE=$RS_URL FAKE_STAT_GNU=1 LANG=ja_JP.UTF-8" run --relay-secrets
check "relay-secrets again over existing token and url: exit 0, replaced in place" '[ "$RC" -eq 0 ] && [ "$(cat "$RD/$TOKEN_NAME")" = "$(cat "$T/rs-token2")" ] && [ "$(meta "$RD")" = "$FYD_NOTIFY_CONF_DIR_MODE" ] && [ "$(meta "$RD/$TOKEN_NAME")" = "$FYD_NOTIFY_CONF_FILE_MODE" ]' "rc=$RC: $(printf '%s' "$OUT" | tail -3)"
rm -rf "$RD"
# root never writes, chmods or follows paths in the site's tree: swap the dir or the token for a symlink while root chowns
for KIND in dir file; do
	rm -rf "$RD" "$RD.moved" "$T/swap.done" "$T/target"
	if [ "$KIND" = dir ]; then mkdir "$T/target"; chmod 700 "$T/target"; else printf 'keep\n' > "$T/target"; chmod 600 "$T/target"; fi
	T_BEFORE="$(meta "$T/target")"
	EXTRA_ENV="$RS_ENV FAKE_CHOWN_SWAP=$KIND FAKE_SWAP_RD=$RD FAKE_SWAP_TARGET=$T/target" run --relay-secrets
	check "swap ($KIND) during chown: exit non-zero (11)" '[ "$RC" -eq 11 ]' "rc=$RC"
	check "swap ($KIND) during chown: the symlink target keeps its mode and content" '[ "$(meta "$T/target")" = "$T_BEFORE" ] && { if [ "$KIND" = dir ]; then [ -z "$(ls -A "$T/target")" ]; else [ "$(cat "$T/target")" = keep ]; fi; }'
	check "swap ($KIND) during chown: every chown went through an open descriptor, none through a path" '! grep -v " /dev/fd/[0-9]*$" "$CHOWN_LOG" | grep -q .'
done
rm -rf "$RD" "$RD.moved" "$T/swap.done" "$T/target"
# the site swaps the token for a symlink after root looked at the path and before root opens it: nothing is chowned
rm -rf "$RD" "$T/statswap.done" "$T/target"; printf 'keep\n' > "$T/target"; chmod 600 "$T/target"
: > "$CHOWN_LOG"
EXTRA_ENV="$RS_ENV FAKE_STAT_SWAP_PATH=$RD/$TOKEN_NAME FAKE_SWAP_TARGET=$T/target" run --relay-secrets
check "swap between look and open: exit 11, no chown at all, target untouched" '[ "$RC" -eq 11 ] && [ ! -s "$CHOWN_LOG" ] && [ "$(cat "$T/target")" = keep ] && [ "$(meta "$T/target")" = 600 ]' "rc=$RC"
rm -rf "$RD" "$T/statswap.done" "$T/target"
# a FIFO (or a symlink to one) put where root is about to open must never be waited on: bounded run, no chown
for KIND in token-fifo dir-fifo token-realfifo; do
	rm -rf "$RD" "$T/statswap.done" "$T/fifo"; mkfifo "$T/fifo"; : > "$CHOWN_LOG"
	SWAP_TARGET="$T/fifo"
	case "$KIND" in
		token-fifo) SWAP_PATH="$RD/$TOKEN_NAME" ;;
		dir-fifo) SWAP_PATH="$RD" ;;
		token-realfifo) SWAP_PATH="$RD/$TOKEN_NAME"; SWAP_TARGET=MKFIFO ;;  # a real FIFO, not a symlink: only O_NONBLOCK saves the open
	esac
	T0="$(date +%s)"
	OUT="$(env SKIP_SSH=1 SKIP_SSH_HOME="$H" SKIP_SSH_WATCH_SRC="$WATCH_STUB" SKIP_SSH_SELFTEST_PATH="$STUB:/usr/bin:/bin:$JQ_DIR" \
		WATCH_ACCOUNT="$ME" VALIDATOR_HOST="$VH" FAKE_CRON_STORE="$STORE" FAKE_CRON_WRITES="$WRITES" \
		PATH="$CRONBIN:$PATH" $RS_ENV FAKE_STAT_SWAP_PATH="$SWAP_PATH" FAKE_SWAP_TARGET="$SWAP_TARGET" \
		timeout 20 bash "$INSTALLER" --relay-secrets 2>&1 </dev/null)"; RC=$?
	printf '%s\n' "$OUT" >> "$ALL_OUT"
	check "$KIND swapped in before the open: ends within 20 s with exit 11, no chown" '[ "$RC" -eq 11 ] && [ ! -s "$CHOWN_LOG" ] && [ "$(( $(date +%s) - T0 ))" -lt 20 ]' "rc=$RC"
done
rm -rf "$RD" "$T/statswap.done" "$T/fifo"
# a token that is already a symlink to a site file: it is replaced, the target is not written or changed
mkdir -p "$RD"; printf 'keep\n' > "$T/target"; chmod 600 "$T/target"; ln -s "$T/target" "$RD/$TOKEN_NAME"
EXTRA_ENV="$RS_ENV" run --relay-secrets
check "pre-planted token symlink: replaced, target untouched, exit 0" '[ "$RC" -eq 0 ] && [ ! -L "$RD/$TOKEN_NAME" ] && [ "$(cat "$T/target")" = keep ] && [ "$(meta "$T/target")" = 600 ] && [ "$(cat "$RD/$TOKEN_NAME")" = "$(cat "$RS_TOKEN")" ]' "rc=$RC"
rm -rf "$RD" "$T/target"
printf 'short\n' > "$T/rs-bad"
EXTRA_ENV="RELAY_TOKEN_FILE=$T/rs-bad RELAY_URL_FILE=$RS_URL" run --relay-secrets
check "relay-secrets: malformed token -> exit 4, nothing written" '[ "$RC" -eq 4 ] && [ ! -e "$RD" ]' "rc=$RC"
printf 'http://ops.example.invalid/notify-relay/put\n' > "$T/rs-bad-url"
EXTRA_ENV="RELAY_TOKEN_FILE=$RS_TOKEN RELAY_URL_FILE=$T/rs-bad-url" run --relay-secrets
check "relay-secrets: malformed URL (not https) -> exit 4, nothing written" '[ "$RC" -eq 4 ] && [ ! -e "$RD" ]' "rc=$RC"
mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" "$RD"
EXTRA_ENV="$RS_ENV" run --relay-secrets
check "relay-secrets: symlink at the secret dir -> exit 5, target untouched" '[ "$RC" -eq 5 ] && [ -z "$(ls -A "$T/elsewhere")" ]' "rc=$RC"
rm -f "$RD"
run --relay-secrets --uninstall
check "--relay-secrets with --uninstall: exit 2" '[ "$RC" -eq 2 ]' "rc=$RC"

# real mode: the token and the URL travel on stdin, never in argv
EXTRA_ENV="$RS_ENV" real --relay-secrets
check "real mode --relay-secrets: exit 0, one remote call" '[ "$RC" -eq 0 ] && [ "$(grep -c "relay-secrets" "$SSH_LOG")" = 1 ]' "rc=$RC: $OUT"
check "real mode --relay-secrets: token and URL never in an ssh argv" '! grep -qF "$(cat "$RS_TOKEN")" "$SSH_LOG" && ! grep -qF "ops.example.invalid" "$SSH_LOG"'
check "real mode --relay-secrets: token is on stdin line 1, URL on line 2, the config on line 3" 'f="$(ls "$SSH_STDIN_DIR"/* | tail -1)"; [ "$(sed -n 1p "$f")" = "$(cat "$RS_TOKEN")" ] && [ "$(sed -n 2p "$f")" = "$(cat "$RS_URL")" ] && [ "$(sed -n 3p "$f" | base64 -d 2>/dev/null | cmp -s - "$REPO/scripts/lib/notify-config.sh"; echo $?)" = 0 ]'
check "real mode --relay-secrets: no validator host in argv or stdin" '! grep -qF "$VH" "$SSH_LOG" && ! grep -qF "$VH" "$SSH_STDIN_DIR"/*'

# uninstall takes the whole watch dir (bin, secrets, spool) and only the block of the crontab
fresh_fixture; cotenant_crontab; cp "$STORE" "$T/orig"
run; EXTRA_ENV="$RS_ENV" run --relay-secrets
check "setup: installed with secrets" '[ "$RC" -eq 0 ] && [ -f "$H/metal-fy-watch/etc/notify-relay/$TOKEN_NAME" ]' "rc=$RC"
run --uninstall
check "uninstall after secrets: watch dir (secrets and spool included) gone, crontab back to the co-tenant lines" \
	'[ "$RC" -eq 0 ] && [ ! -e "$H/metal-fy-watch" ] && cmp -s "$STORE" "$T/orig"' "rc=$RC"

# ==============================================================================
# secrets never printed, across every run above
# ==============================================================================
check "no run printed the validator host" '! grep -qF "$VH" "$ALL_OUT"'
check "no run printed the relay token or the URL" '! grep -qF "$(cat "$RS_TOKEN")" "$ALL_OUT" && ! grep -qF "ops.example.invalid" "$ALL_OUT"'
# (the refusal of a removed flag echoes the flag the operator typed: that one line is the only allowed mention)
# (two lines may name an old key on purpose: the refusal of a removed flag, and the report of a removed key in an older watch.env)
check "no run printed an ntfy or topic word" '! grep -v "^ERROR (2): unknown arg: " "$ALL_OUT" | grep -v "^etc/watch.env: update (changed keys: " | grep -qiE "ntfy|topic"'
check "no run printed the web host or key path" '! grep -qF 198.51.100.23 "$ALL_OUT" && ! grep -qF "$T/key" "$ALL_OUT"'

echo
t_summary install-web-host-external-watch
