#!/usr/bin/env bash
# tests/install-notify-route/test-install-notify-route.sh — contract of scripts/install-notify-route.sh (spec 5.2, 9.2; property 14).
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. Only temp dirs; chown and stat are fakes; never touches the real cron dir or /etc.
# INSTALL_NOTIFY_ROUTE_OVERRIDE=<path> tries another copy of the installer (the mutation net uses it).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "${REPO_ROOT}/tests/lib/tmpdir-guard.sh"   # before any HOME change: it protects the real HOME
INSTALLER="${INSTALL_NOTIFY_ROUTE_OVERRIDE:-$REPO_ROOT/scripts/install-notify-route.sh}"
# shellcheck source=scripts/lib/notify-config.sh
. "$REPO_ROOT/scripts/lib/notify-config.sh"
# shellcheck source=scripts/lib/cron-filename-guard.sh
. "$REPO_ROOT/scripts/lib/cron-filename-guard.sh"
URL='https://ops.example.invalid/notify-relay/put'

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "ok   - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (expected [$2] got [$3])"; fi; }
chk() { local name=$1; shift; if "$@"; then ok "$name"; else fail "$name"; fi; }
same() { if cmp -s "$2" "$3"; then ok "$1"; else fail "$1 (bytes differ)"; fi; }
mode_of() { # octal permission bits incl. setgid (BSD %Lp drops setgid)
  local bsd_mode
  stat -c '%a' "$1" 2>/dev/null && return 0
  bsd_mode="$(stat -f '%p' "$1")" || return 1
  printf '%o\n' $(( 8#$bsd_mode & 8#7777 ))
}

TMP_ROOT="$(tg_make_tmpdir install-route-test)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$TMP_ROOT"' EXIT
export TMPDIR="$TMP_ROOT"
mkdir -p "$TMP_ROOT/t"

TOKEN="$(LC_ALL=C tr -dc 'A-Za-z0-9_-' < /dev/urandom | head -c 43)"
CRON="$TMP_ROOT/cron"
BACKUP="$TMP_ROOT/backup"
CONF="$TMP_ROOT/etc/notify-relay"
SPOOL="$TMP_ROOT/var/notify-spool"
OLD_TOPIC="$TMP_ROOT/etc/old-topic"
OUT="$TMP_ROOT/out"
ERR="$TMP_ROOT/err"

# <G>: a non-zero group of the runner that is neither its primary group nor a group of user nobody. The fake stat reports
# it as the group of the fake checkout, so reading the group from anywhere else (a real file made by the runner has the
# primary group) is told apart, and "nobody" is an account outside it. No such group -> the scenes below FAIL.
GID_G=''
RUN_GID="$(id -g)"
for g in $(id -G); do
  if [ "$g" = 0 ] || [ "$g" = "$RUN_GID" ]; then continue; fi
  case " $(id -G nobody 2>/dev/null) " in *" $g "*) continue ;; esac
  GID_G="$g"; break
done
if [ -n "$GID_G" ]; then ok "0 group $GID_G differs from the primary group $RUN_GID and from 0"; else fail "0 no supplementary group usable as <G> (scenes below FAIL)"; GID_G=999999; fi
ME="$(id -un)"

# A fake checkout: a flush script (stub), the real linter (copied), no side-effects.sh.
REPO="$TMP_ROOT/repo"
mkdir -p "$REPO/scripts"
printf '#!/usr/bin/env bash\ntrue\n' > "$REPO/scripts/notify-flush.sh"
cp "$REPO_ROOT/scripts/check-cron-file.sh" "$REPO/scripts/check-cron-file.sh"
chmod +x "$REPO/scripts/notify-flush.sh" "$REPO/scripts/check-cron-file.sh"

# Fake chown (logs; fails on request), fake chmod (logs, then really chmods: a sandbox drops the setgid bit, so the
# mode asked for is read from the log) and stat (the fake checkout's group is <G>, or 0 on request).
FAKEBIN="$TMP_ROOT/fakebin"; mkdir -p "$FAKEBIN"
REAL_STAT="$(command -v stat)"
REAL_CHMOD="$(command -v chmod)"
CHOWN_LOG="$TMP_ROOT/chown.log"
ORDER_LOG="$TMP_ROOT/order.log"   # every chown and chmod call, in order
cat > "$FAKEBIN/chown" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$CHOWN_LOG"
echo "chown $*" >> "$ORDER_LOG"
[ -z "${CHOWN_FAIL:-}" ]
FAKE
cat > "$FAKEBIN/chmod" <<FAKE
#!/usr/bin/env bash
echo "chmod \$*" >> "\$ORDER_LOG"
exec "$REAL_CHMOD" "\$@"
FAKE
cat > "$FAKEBIN/stat" <<FAKE
#!/usr/bin/env bash
last="\${@: -1}"
if [ "\$last" = "$REPO" ] && { [ "\${1:-}" = '-c' ] || [ "\${1:-}" = '-f' ]; } && [ "\${2:-}" = '%g' ]; then
  if [ -n "\${STAT_GID0:-}" ]; then echo 0; elif [ -n "\${STAT_GID_BAD:-}" ]; then echo "\$STAT_GID_BAD"; else echo "$GID_G"; fi
  exit 0
fi
exec "$REAL_STAT" "\$@"
FAKE
"$REAL_CHMOD" +x "$FAKEBIN/chown" "$FAKEBIN/chmod" "$FAKEBIN/stat"
export CHOWN_LOG ORDER_LOG PATH="$FAKEBIN:$PATH"

# run <args...> — the installer against the temp places; stdout in $OUT, stderr in $ERR, rc in $RC.
run() {
  FYD_NOTIFY_CONF_DIR="$CONF" FYD_NOTIFY_SPOOL_DIR="$SPOOL" FYD_CRON_DIR="$CRON" FYD_BACKUP_DIR="$BACKUP" \
    FYD_OLD_TOPIC_FILE="$OLD_TOPIC" FYD_REPO_PATH="$REPO" FYD_CRON_USER="${RUN_CRON_USER:-$ME}" \
    bash "$INSTALLER" "$@" > "$OUT" 2> "$ERR" < /dev/null
  RC=$?
}
run_in() { # stdin_text args...
  local text="$1"; shift
  printf '%s' "$text" | FYD_NOTIFY_CONF_DIR="$CONF" FYD_NOTIFY_SPOOL_DIR="$SPOOL" FYD_CRON_DIR="$CRON" FYD_BACKUP_DIR="$BACKUP" \
    FYD_OLD_TOPIC_FILE="$OLD_TOPIC" FYD_REPO_PATH="$REPO" FYD_CRON_USER="${RUN_CRON_USER:-$ME}" \
    bash "$INSTALLER" "$@" > "$OUT" 2> "$ERR"
  RC=$?
}
fresh() { rm -rf "${CONF:?}" "${SPOOL:?}" "${CRON:?}" "${BACKUP:?}" "${OLD_TOPIC:?}" "${TMP_ROOT:?}/etc" "${TMP_ROOT:?}/var"; mkdir -p "$TMP_ROOT/etc" "$TMP_ROOT/var" "$CRON"; : > "$CHOWN_LOG"; : > "$ORDER_LOG"; }
snap() { rm -rf "${TMP_ROOT:?}/snap"; mkdir -p "$TMP_ROOT/snap"; cp -p "$CRON"/* "$TMP_ROOT/snap/" 2>/dev/null || true; }
tree_count() { find "$TMP_ROOT" -not -path "$OUT" -not -path "$ERR" -not -path "$TMP_ROOT/snap*" | wc -l | tr -d ' '; }

# --- 1 install-secrets
fresh
run_in "$TOKEN
$URL
" --install-secrets
eq "1 rc" 0 "$RC"
eq "1 dir mode" 750 "$(mode_of "$CONF")"
eq "1 token mode" 640 "$(mode_of "$CONF/token")"
eq "1 url mode" 640 "$(mode_of "$CONF/url")"
eq "1 token content" "$TOKEN" "$(cat "$CONF/token")"
eq "1 token ends with one newline" 44 "$(wc -c < "$CONF/token" | tr -d ' ')"
eq "1 url content" "$URL" "$(cat "$CONF/url")"
eq "1 no stray temp files" 2 "$(find "$CONF" -mindepth 1 | wc -l | tr -d ' ')"
eq "1 chown called 3 times" 3 "$(wc -l < "$CHOWN_LOG" | tr -d ' ')"
eq "1 chown always 0:G (the group of the checkout)" 3 "$(grep -c "^0:${GID_G} " "$CHOWN_LOG")"
chk "1 chown on the dir" grep -qxF "0:${GID_G} ${CONF}" "$CHOWN_LOG"
chk "1 stderr empty" [ ! -s "$ERR" ]
if grep -qF -e "$TOKEN" -e "ops.example.invalid" "$OUT" "$ERR"; then fail "1 output leaks a secret"; else ok "1 output has no token or URL"; fi
eq "1 output words" "installed: token (640)" "$(sed -n 1p "$OUT")"
# overwrite replaces
TOKEN2="$(LC_ALL=C tr -dc 'A-Za-z0-9_-' < /dev/urandom | head -c 43)"
run_in "$TOKEN2
$URL
" --install-secrets
eq "1 overwrite content" "$TOKEN2" "$(cat "$CONF/token")"
# bad inputs: exit 4, nothing written
bad_case() { # name stdin
  fresh
  run_in "$2" --install-secrets
  eq "1 $1 rc" 4 "$RC"
  chk "1 $1 wrote nothing" [ ! -e "$CONF" ]
  if grep -qF -e "$TOKEN" -e "ops.example.invalid" -e "evil.example" "$OUT" "$ERR"; then fail "1 $1 leaks"; else ok "1 $1 no leak"; fi
}
bad_case "short token" "abc
$URL
"
bad_case "http other host" "$TOKEN
http://evil.example/notify-relay/put
"
bad_case "three lines" "$TOKEN
$URL
extra
"
bad_case "only one line" "$TOKEN
"
bad_case "empty stdin" ""
bad_case "blank third line" "$TOKEN
$URL

"
# an old 700/600 install is repaired
fresh; mkdir -p "$CONF"; chmod 700 "$CONF"; echo old > "$CONF/token"; echo old > "$CONF/url"; chmod 600 "$CONF/token" "$CONF/url"
run_in "$TOKEN
$URL
" --install-secrets
eq "1 old dir repaired rc" 0 "$RC"
eq "1 old dir mode" 750 "$(mode_of "$CONF")"
eq "1 old token mode" 640 "$(mode_of "$CONF/token")"
eq "1 old url mode" 640 "$(mode_of "$CONF/url")"
# group 0 / unreadable group -> exit 5, nothing written, no chown; a dry run is stopped too
fresh
STAT_GID0=1 run_in "$TOKEN
$URL
" --install-secrets
eq "1 group 0 rc" 5 "$RC"
chk "1 group 0 wrote nothing" [ ! -e "$CONF" ]
eq "1 group 0: no chown" 0 "$(wc -l < "$CHOWN_LOG" | tr -d ' ')"
eq "1 group 0: one fixed stderr line" "ERROR: checkout group unusable" "$(cat "$ERR")"
STAT_GID0=1 run_in "$TOKEN
$URL
" --install-secrets --dry-run
eq "1 dry-run group 0 rc" 5 "$RC"
STAT_GID_BAD='x1' run_in "$TOKEN
$URL
" --install-secrets
eq "1 malformed group rc" 5 "$RC"
chk "1 malformed group wrote nothing" [ ! -e "$CONF" ]
# chown fails -> exit 3, nothing left
fresh
CHOWN_FAIL=1 run_in "$TOKEN
$URL
" --install-secrets
eq "1 chown fail rc" 3 "$RC"
chk "1 chown fail: nothing left (new dir)" [ ! -e "$CONF" ]
fresh; mkdir -p "$CONF"
CHOWN_FAIL=1 run_in "$TOKEN
$URL
" --install-secrets
eq "1 chown fail rc (existing dir)" 3 "$RC"
eq "1 chown fail: no stray files (existing dir)" 0 "$(find "$CONF" -mindepth 1 | wc -l | tr -d ' ')"
if grep -qF -e "$TOKEN" "$OUT" "$ERR"; then fail "1 chown fail leaks"; else ok "1 chown fail no leak"; fi

# --- 2 install-spool
fresh
run --install-spool
eq "2 rc" 0 "$RC"
eq "2 the mode asked for is 2770 (setgid), the table's value" "chmod 2770 ${SPOOL}" "$(grep "^chmod .* ${SPOOL}\$" "$ORDER_LOG" | tail -n 1)"
eq "2 the table's value is 2770" 2770 "$FYD_NOTIFY_SPOOL_DIR_MODE_VALIDATOR_HOST"
eq "2 chown once, 0:G" "0:${GID_G} ${SPOOL}" "$(cat "$CHOWN_LOG")"
eq "2 chown comes before chmod (chown clears setgid)" "chown 0:${GID_G} ${SPOOL}|chmod 2770 ${SPOOL}" \
  "$(grep " ${SPOOL}\$" "$ORDER_LOG" | tr '\n' '|' | sed 's/|$//')"
eq "2 empty dir" 0 "$(find "$SPOOL" -mindepth 1 | wc -l | tr -d ' ')"
# whether the disk holds setgid depends on the runner (a sandbox drops it); read the disk only where it can
PROBE="$TMP_ROOT/t/setgid-probe"; mkdir "$PROBE"; chmod 2770 "$PROBE"
if [ "$(mode_of "$PROBE")" = 2770 ]; then
  eq "2 on disk the mode is 2770" 2770 "$(mode_of "$SPOOL")"
else
  echo "SKIP - 2 on-disk setgid (this runner drops the setgid bit; the mode asked for is checked above)"
fi
run --install-spool
eq "2 second run rc" 0 "$RC"
: > "$ORDER_LOG"
chmod 700 "$SPOOL"; : > "$CHOWN_LOG"; : > "$ORDER_LOG"
run --install-spool
eq "2 a 700 dir gets chown and chmod 2770 again" "chown 0:${GID_G} ${SPOOL}|chmod 2770 ${SPOOL}" \
  "$(grep " ${SPOOL}\$" "$ORDER_LOG" | tr '\n' '|' | sed 's/|$//')"
# files already in the spool are left alone
printf 'x' > "$SPOOL/1700000000-aaaaaaaaaaaaaaaa.json"
run --install-spool
eq "2 existing spool file kept" 1 "$(find "$SPOOL" -mindepth 1 | wc -l | tr -d ' ')"
# group 0 -> exit 5, nothing created
fresh
STAT_GID0=1 run --install-spool
eq "2 group 0 rc" 5 "$RC"
chk "2 group 0 created nothing" [ ! -e "$SPOOL" ]
# chown fails -> exit 3, a new dir is removed again
fresh
CHOWN_FAIL=1 run --install-spool
eq "2 chown fail rc" 3 "$RC"
chk "2 chown fail: nothing left" [ ! -e "$SPOOL" ]
# a symlink or a plain file at the spool path -> exit 8, nothing changed
fresh; mkdir -p "$TMP_ROOT/var/elsewhere"; ln -s "$TMP_ROOT/var/elsewhere" "$SPOOL"
run --install-spool
eq "2 symlink rc" 8 "$RC"
chk "2 symlink target untouched" [ "$(mode_of "$TMP_ROOT/var/elsewhere")" != 2770 ]
fresh; : > "$SPOOL"
run --install-spool
eq "2 plain file rc" 8 "$RC"
chk "2 plain file still a file" [ -f "$SPOOL" ]

# --- 3 install-flush-cron
fresh
run --install-flush-cron
eq "3 rc" 0 "$RC"
FLUSH="$CRON/$FYD_NOTIFY_FLUSH_CRON_FILE"
chk "3 file exists under the cron name" [ -f "$FLUSH" ]
chk "3 the cron name is one cron would run" is_cron_executed_filename "$FYD_NOTIFY_FLUSH_CRON_FILE"
eq "3 file mode 644" 644 "$(mode_of "$FLUSH")"
eq "3 SHELL line" 1 "$(grep -cxF 'SHELL=/bin/bash' "$FLUSH")"
eq "3 FY_LIVE=1 line" 1 "$(grep -cxF 'FY_LIVE=1' "$FLUSH")"
eq "3 command line: schedule, account, script, tag" "*/15 * * * * ${ME} bash ${REPO}/scripts/notify-flush.sh 2>&1 | logger -t metal-notify-flush" \
  "$(grep -vE '^[[:space:]]*(#|$)' "$FLUSH" | grep -vE '^[A-Z_]+=')"
fl_live="$(grep -n '^FY_LIVE=1$' "$FLUSH" | cut -d: -f1)"; fl_cmd="$(grep -n 'notify-flush.sh' "$FLUSH" | grep -v '^[0-9]*:#' | cut -d: -f1)"
chk "3 FY_LIVE=1 comes before the command (env head)" [ "$fl_live" -lt "$fl_cmd" ]
bash "$REPO/scripts/check-cron-file.sh" "$FLUSH" > "$TMP_ROOT/t/lint" 2>&1; eq "3 the file passes check-cron-file.sh" 0 "$?"
# without FY_LIVE=1 the same checker refuses (so the checker, not luck, is what passes the file above)
grep -vxF 'FY_LIVE=1' "$FLUSH" > "$TMP_ROOT/t/nolive"
bash "$REPO/scripts/check-cron-file.sh" "$TMP_ROOT/t/nolive" > "$TMP_ROOT/t/lint2" 2>&1; eq "3 the checker refuses the file without FY_LIVE=1" 1 "$?"
chk "3 first install: no backup" [ ! -e "$BACKUP" ]
# idempotent
snap
run --install-flush-cron
eq "3 second run rc" 0 "$RC"
chk "3 second run says no change" grep -q 'no change' "$OUT"
chk "3 second run: no backup" [ ! -e "$BACKUP" ]
same "3 second run: file unchanged" "$TMP_ROOT/snap/$FYD_NOTIFY_FLUSH_CRON_FILE" "$FLUSH"
# a differing file is backed up and replaced
printf 'SHELL=/bin/bash\nOLD\n' > "$FLUSH"
run --install-flush-cron
eq "3 differing file rc" 0 "$RC"
chk "3 differing file: backup taken" [ -f "$BACKUP/$FYD_NOTIFY_FLUSH_CRON_FILE" ]
eq "3 differing file: backup holds the old bytes" 'OLD' "$(sed -n 2p "$BACKUP/$FYD_NOTIFY_FLUSH_CRON_FILE")"
eq "3 differing file: replaced" 1 "$(grep -cxF 'FY_LIVE=1' "$FLUSH")"
# the account must be in the group of the checkout: nobody is not; root and unknown are refused
fresh
RUN_CRON_USER=nobody run --install-flush-cron
eq "3 account outside the group rc" 9 "$RC"
chk "3 account outside the group: nothing written" [ ! -e "$FLUSH" ]
RUN_CRON_USER=root run --install-flush-cron
eq "3 root account rc" 9 "$RC"
RUN_CRON_USER=no_such_user_zz run --install-flush-cron
eq "3 unknown account rc" 9 "$RC"
# group 0 -> exit 5 (even for the cron file); a missing flush script -> exit 7; a missing checker -> exit 6
STAT_GID0=1 run --install-flush-cron
eq "3 group 0 rc" 5 "$RC"
mv "$REPO/scripts/notify-flush.sh" "$TMP_ROOT/t/flush.keep"
run --install-flush-cron
eq "3 missing flush script rc" 7 "$RC"
mv "$TMP_ROOT/t/flush.keep" "$REPO/scripts/notify-flush.sh"
mv "$REPO/scripts/check-cron-file.sh" "$TMP_ROOT/t/checker.keep"
run --install-flush-cron
eq "3 missing checker rc" 6 "$RC"
chk "3 missing checker: nothing written" [ ! -e "$FLUSH" ]
# a checker that refuses -> exit 6, nothing written
printf '#!/usr/bin/env bash\nexit 1\n' > "$REPO/scripts/check-cron-file.sh"; chmod +x "$REPO/scripts/check-cron-file.sh"
run --install-flush-cron
eq "3 refusing checker rc" 6 "$RC"
chk "3 refusing checker: nothing written" [ ! -e "$FLUSH" ]
mv "$TMP_ROOT/t/checker.keep" "$REPO/scripts/check-cron-file.sh"

# --- 4 strip-old-env: only the two old lines go; every other byte stays
fresh
HDR=$'# header\nSHELL=/bin/bash\nPATH=/usr/bin:/bin\nFY_LIVE=1\n'
HC='*/5 * * * * root /srv/a.sh'
printf '%sFYD_NOTIFY=/srv/x/scripts/notify-relay-put.sh\nNTFY_TOPIC_FILE=/etc/freedom-yield/ntfy-topic\n%s\n0 1 * * * root /srv/b.sh\n' "$HDR" "$HC" > "$CRON/metal-a"
printf '%sNTFY_TOPIC_FILE=/etc/freedom-yield/ntfy-topic\n@reboot root /srv/c.sh\n' "$HDR" > "$CRON/freedom-yield-b"
printf 'SHELL=/bin/bash\nFYD_NOTIFY=/x/y.sh\n%s' "$HC" > "$CRON/metal-nonl"
printf '%s%s\n' "$HDR" "$HC" > "$CRON/metal-clean"
printf 'FYD_NOTIFY_CONF_DIR=/x\nFYD_NOTIFY_SPOOL_DIR=/y\nANCHOR_NOTIFY=/x/y.sh\nWATCH_NOTIFY=/x/y.sh\nNOTIFY=/x/y.sh\nFYD_NOTIFY_X = 1\n# FYD_NOTIFY=/in/a/comment\nNTFY_TOPIC_FILES=/z\n%s\n' "$HC" > "$CRON/metal-keep"
printf '  FYD_NOTIFY =/sp\n\tNTFY_TOPIC_FILE = /sp2\n%s\n' "$HC" > "$CRON/metal-space"
printf 'FYD_NOTIFY=/x\nNTFY_TOPIC_FILE=/y\n%s\n' "$HC" > "$CRON/other-project"
printf 'FYD_NOTIFY=/x\n%s\n' "$HC" > "$CRON/metal-x.bak-20261124"
printf 'NTFY_TOPIC_FILE=/y\n%s\n' "$HC" > "$CRON/freedom-yield-y.disabled"
snap
run --strip-old-env
eq "4 rc" 0 "$RC"
# expected bytes, written out by hand (not derived by the same grep the installer uses)
printf '%s%s\n0 1 * * * root /srv/b.sh\n' "$HDR" "$HC" > "$TMP_ROOT/t/want-a"
printf '%s@reboot root /srv/c.sh\n' "$HDR" > "$TMP_ROOT/t/want-b"
printf 'SHELL=/bin/bash\n%s' "$HC" > "$TMP_ROOT/t/want-nonl"
printf 'FYD_NOTIFY_CONF_DIR=/x\nFYD_NOTIFY_SPOOL_DIR=/y\nANCHOR_NOTIFY=/x/y.sh\nWATCH_NOTIFY=/x/y.sh\nNOTIFY=/x/y.sh\nFYD_NOTIFY_X = 1\n# FYD_NOTIFY=/in/a/comment\nNTFY_TOPIC_FILES=/z\n%s\n' "$HC" > "$TMP_ROOT/t/want-keep"
printf '%s\n' "$HC" > "$TMP_ROOT/t/want-space"
same "4 metal-a: only the two lines gone" "$TMP_ROOT/t/want-a" "$CRON/metal-a"
same "4 freedom-yield-b: only the topic line gone, @reboot kept" "$TMP_ROOT/t/want-b" "$CRON/freedom-yield-b"
same "4 no trailing newline kept, the line before it gone" "$TMP_ROOT/t/want-nonl" "$CRON/metal-nonl"
same "4 clean file: byte for byte the same" "$TMP_ROOT/snap/metal-clean" "$CRON/metal-clean"
same "4 other env names, a comment and a longer name are kept" "$TMP_ROOT/t/want-keep" "$CRON/metal-keep"
same "4 indented and spaced forms go" "$TMP_ROOT/t/want-space" "$CRON/metal-space"
same "4 other-project untouched" "$TMP_ROOT/snap/other-project" "$CRON/other-project"
same "4 .bak untouched" "$TMP_ROOT/snap/metal-x.bak-20261124" "$CRON/metal-x.bak-20261124"
same "4 .disabled untouched" "$TMP_ROOT/snap/freedom-yield-y.disabled" "$CRON/freedom-yield-y.disabled"
for n in metal-a freedom-yield-b metal-nonl metal-space; do
  same "4 $n: backup holds the old bytes" "$TMP_ROOT/snap/$n" "$BACKUP/$n"
done
chk "4 clean file: no backup" [ ! -e "$BACKUP/metal-clean" ]
chk "4 skipped word" grep -q '^skipped (not a cron-executed filename): metal-x.bak-20261124$' "$OUT"
eq "4 summary line" "summary: stripped 4, ok 2, skipped (not cron-executed) 2" "$(grep '^summary:' "$OUT")"
eq "4 no old line left in any metal-* or freedom-yield-* file that cron runs" 0 \
  "$(grep -lE '^[[:space:]]*(FYD_NOTIFY|NTFY_TOPIC_FILE)[[:space:]]*=' "$CRON/metal-a" "$CRON/freedom-yield-b" "$CRON/metal-nonl" "$CRON/metal-space" "$CRON/metal-clean" "$CRON/metal-keep" | wc -l | tr -d ' ')"
# second run: nothing to do, nothing backed up
snap; rm -rf "${BACKUP:?}"
run --strip-old-env
eq "4 second run rc" 0 "$RC"
eq "4 second run summary" "summary: stripped 0, ok 6, skipped (not cron-executed) 2" "$(grep '^summary:' "$OUT")"
chk "4 second run: no backup dir" [ ! -e "$BACKUP" ]
same "4 second run: metal-a unchanged" "$TMP_ROOT/snap/metal-a" "$CRON/metal-a"
# a file that keeps its mode
fresh
printf '%sNTFY_TOPIC_FILE=/p\n%s\n' "$HDR" "$HC" > "$CRON/metal-m"; chmod 640 "$CRON/metal-m"
run --strip-old-env
eq "4 the mode of a stripped file is kept" 640 "$(mode_of "$CRON/metal-m")"

# --- 5 remove-topic-file
fresh
printf 'x\n' > "$OLD_TOPIC"
run --remove-topic-file
eq "5 rc" 0 "$RC"
chk "5 file gone" [ ! -e "$OLD_TOPIC" ]
eq "5 word" "removed: old topic file" "$(cat "$OUT")"
run --remove-topic-file
eq "5 second run rc" 0 "$RC"
eq "5 second run word" "absent: old topic file" "$(cat "$OUT")"
# a symlink is removed as a link; its target stays
printf 'keep\n' > "$TMP_ROOT/t/target"; ln -s "$TMP_ROOT/t/target" "$OLD_TOPIC"
run --remove-topic-file
chk "5 link removed" [ ! -L "$OLD_TOPIC" ]
chk "5 link target kept" [ -f "$TMP_ROOT/t/target" ]

# --- 6 dry-run changes nothing in any mode
fresh
printf '%sFYD_NOTIFY=/x\nNTFY_TOPIC_FILE=/y\n%s\n' "$HDR" "$HC" > "$CRON/metal-a"
printf 'x\n' > "$OLD_TOPIC"
snap; stamp="$TMP_ROOT/stamp"; : > "$stamp"; sleep 1
before="$(tree_count)"
run_in "$TOKEN
$URL
" --install-secrets --dry-run
eq "6 install-secrets dry rc" 0 "$RC"
run --install-spool --dry-run
eq "6 install-spool dry rc" 0 "$RC"
run --install-flush-cron --dry-run
eq "6 install-flush-cron dry rc" 0 "$RC"
chk "6 install-flush-cron dry says would install" grep -q '^would install:' "$OUT"
run --strip-old-env --dry-run
eq "6 strip-old-env dry rc" 0 "$RC"
chk "6 strip-old-env dry summary word" grep -q '^DRY-RUN summary:' "$OUT"
run --remove-topic-file --dry-run
eq "6 remove-topic-file dry rc" 0 "$RC"
eq "6 dry-run never calls chown" 0 "$(wc -l < "$CHOWN_LOG" | tr -d ' ')"
eq "6 no new paths and none removed" "$before" "$(tree_count)"
eq "6 nothing newer than the stamp anywhere under the temp root" 0 \
  "$(find "$TMP_ROOT" -newer "$stamp" -not -path "$OUT" -not -path "$ERR" -not -path "$stamp" -not -path "$TMP_ROOT/snap*" -not -path "$TMP_ROOT" | wc -l | tr -d ' ')"
same "6 cron file unchanged" "$TMP_ROOT/snap/metal-a" "$CRON/metal-a"
chk "6 topic file still there" [ -f "$OLD_TOPIC" ]
chk "6 no backup dir" [ ! -e "$BACKUP" ]
chk "6 no conf dir" [ ! -e "$CONF" ]
chk "6 no spool dir" [ ! -e "$SPOOL" ]
chk "6 no flush cron file" [ ! -e "$CRON/$FYD_NOTIFY_FLUSH_CRON_FILE" ]

# --- 7 usage errors
run; eq "7 no mode" 1 "$RC"
run --install-spool --strip-old-env; eq "7 two modes" 1 "$RC"
run --install-spool --install-spool; eq "7 same mode twice" 1 "$RC"
run --dry-run; eq "7 only dry-run" 1 "$RC"
run --bogus; eq "7 unknown arg" 1 "$RC"
run --install-spool extra; eq "7 extra arg" 1 "$RC"
run --enable-cron; eq "7 the old mode names are gone (enable-cron)" 1 "$RC"
run --uninstall-secrets; eq "7 the old mode names are gone (uninstall-secrets)" 1 "$RC"

# --- 8 root requirement (not pointed at temp places)
if [ "$(id -u)" -eq 0 ]; then
  echo "SKIP - 8 root requirement (running as root)"
else
  unset_all() { env -u FYD_CRON_DIR -u FYD_NOTIFY_CONF_DIR -u FYD_NOTIFY_SPOOL_DIR -u FYD_OLD_TOPIC_FILE FYD_REPO_PATH="$REPO" "$@"; }
  unset_all bash "$INSTALLER" --strip-old-env > "$OUT" 2> "$ERR" < /dev/null; eq "8 strip-old-env as non-root" 2 "$?"
  unset_all bash "$INSTALLER" --install-flush-cron --dry-run > "$OUT" 2> "$ERR" < /dev/null; eq "8 install-flush-cron dry as non-root" 2 "$?"
  unset_all bash "$INSTALLER" --install-spool > "$OUT" 2> "$ERR" < /dev/null; eq "8 install-spool as non-root" 2 "$?"
  unset_all bash "$INSTALLER" --remove-topic-file > "$OUT" 2> "$ERR" < /dev/null; eq "8 remove-topic-file as non-root" 2 "$?"
  printf '%s\n%s\n' "$TOKEN" "$URL" | unset_all bash "$INSTALLER" --install-secrets > "$OUT" 2> "$ERR"; eq "8 install-secrets as non-root" 2 "$?"
  # an empty (not unset) override does not waive root
  FYD_CRON_DIR='' FYD_REPO_PATH="$REPO" bash "$INSTALLER" --strip-old-env > "$OUT" 2> "$ERR" < /dev/null; eq "8 empty FYD_CRON_DIR" 2 "$?"
  FYD_NOTIFY_SPOOL_DIR='' FYD_REPO_PATH="$REPO" bash "$INSTALLER" --install-spool > "$OUT" 2> "$ERR" < /dev/null; eq "8 empty FYD_NOTIFY_SPOOL_DIR" 2 "$?"
  FYD_OLD_TOPIC_FILE='' FYD_REPO_PATH="$REPO" bash "$INSTALLER" --remove-topic-file > "$OUT" 2> "$ERR" < /dev/null; eq "8 empty FYD_OLD_TOPIC_FILE" 2 "$?"
fi

# --- 9 the installer is the only script that names the old topic file
eq "9 the old topic file name is in the installer only (as one definition line)" 1 \
  "$(grep -cE '^ROUTE_OLD_TOPIC_FILE_DEFAULT=.*ntfy-topic' "$REPO_ROOT/scripts/install-notify-route.sh")"
eq "9 the installer names the old topic file nowhere else" 1 "$(grep -c 'ntfy-topic' "$REPO_ROOT/scripts/install-notify-route.sh")"

echo "SUMMARY: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
