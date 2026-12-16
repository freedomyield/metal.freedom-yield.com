#!/usr/bin/env bash
# tests/mac-watch/test-install-mac-watch.sh — tests for scripts/operator-local/install-mac-watch.sh.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
# HOME is a temp dir; uname, launchctl and plutil are fakes first on PATH (the fake launchctl records every
# call). The real ~/Library, launchctl, network and notify are never touched. Runs on Linux too.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
INSTALL="$ROOT/scripts/operator-local/install-mac-watch.sh"
# shellcheck source=tests/lib/assert.sh
. "$ROOT/tests/lib/assert.sh"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$ROOT/tests/lib/tmpdir-guard.sh"
T="$(tg_make_tmpdir mac-watch-install)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT

FAKE_BIN="$T/fakebin"
FAKE_STATE="$T/fakestate"
mkdir -p "$FAKE_BIN" "$FAKE_STATE"

cat >"$FAKE_BIN/uname" <<'FAKE'
#!/bin/sh
printf '%s\n' "${FAKE_UNAME:-Darwin}"
FAKE
cat >"$FAKE_BIN/launchctl" <<'FAKE'
#!/bin/sh
# Fake launchctl: logs the call; "registered" is the marker file under $FAKE_STATE.
printf '%s\n' "$*" >>"$FAKE_STATE/launchctl.log"
case "$1" in
  print)
    [ -f "$FAKE_STATE/registered" ] || exit 1
    # After a lagging bootout, "registered" is still answered for LAG more prints.
    if [ -f "$FAKE_STATE/lag" ]; then
      n=$(cat "$FAKE_STATE/lag")
      if [ "$n" -le 0 ]; then rm -f "$FAKE_STATE/registered" "$FAKE_STATE/lag"; exit 1; fi
      echo $((n - 1)) >"$FAKE_STATE/lag"
    fi
    exit 0 ;;
  bootstrap)
    [ "${FAKE_BOOTSTRAP_FAIL:-0}" = 1 ] && exit 5
    : >"$FAKE_STATE/registered" ;;
  bootout)
    [ "${FAKE_BOOTOUT_STICKY:-0}" = 1 ] && exit 0
    if [ -n "${FAKE_BOOTOUT_LAG:-}" ]; then echo "$FAKE_BOOTOUT_LAG" >"$FAKE_STATE/lag"; exit 0; fi
    rm -f "$FAKE_STATE/registered" ;;
  *) exit 64 ;;
esac
FAKE
cat >"$FAKE_BIN/plutil" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >>"$FAKE_STATE/plutil.log"
FAKE
cat >"$FAKE_BIN/sleep" <<'FAKE'
#!/bin/sh
# Fake sleep: records the call, never waits.
printf '%s\n' "$*" >>"$FAKE_STATE/sleep.log"
FAKE
chmod +x "$FAKE_BIN/uname" "$FAKE_BIN/launchctl" "$FAKE_BIN/plutil" "$FAKE_BIN/sleep"

# A fake notify CLI: reads stdin, records it, prints the success JSON. Run as `python -I <this> send`.
FAKE_NOTIFY="$T/fake-notify.py"
cat >"$FAKE_NOTIFY" <<'FAKE'
import os, sys
data = sys.stdin.read()
with open(os.path.join(os.environ["FAKE_STATE"], "notify-input.json"), "w") as handle:
    handle.write(data)
print('{"ok": true, "sent": true}')
FAKE

CONFIG_REL="$(bash -c ". '$ROOT/scripts/lib/operator-paths.sh'; printf %s \"\$FYD_PROJECT_CONFIG_REL\"")"
LABEL=com.freedom-yield.metal.mac-watch
STATE_REL=.local/state/metal.freedom-yield.com/mac-watch

# t_check NAME cmd... — pass when cmd succeeds (an if, so a failing t_pass can never turn into a fail line).
t_check() {
  local name=$1; shift
  if "$@"; then t_pass "$name"; else t_fail "$name"; fi
}
all_exist() { local f; for f in "$@"; do [ -e "$f" ] || return 1; done; }
none_exist() { local f; for f in "$@"; do [ ! -e "$f" ] || return 1; done; }
log_has() { grep -q -- "$1" "$2"; }

new_home() {
  H="$T/home.$1"
  rm -rf "$H"; mkdir -p "$H/Library/LaunchAgents"
  : >"$FAKE_STATE/launchctl.log"; : >"$FAKE_STATE/plutil.log"; rm -f "$FAKE_STATE/registered" "$FAKE_STATE/notify-input.json" "$FAKE_STATE/lag" "$FAKE_STATE/sleep.log"
  COPY="$H/$CONFIG_REL/scripts/mac-watch.py"
  PLIST="$H/Library/LaunchAgents/$LABEL.plist"
}
inst() { # inst <args...> — runs the installer with the fakes; HOME = $H
  HOME="$H" PATH="$FAKE_BIN:$PATH" FAKE_STATE="$FAKE_STATE" NOTIFY_CLI="${NOTIFY_CLI_FOR_TEST:-$FAKE_NOTIFY}" \
    bash "$INSTALL" "$@" >"$T/out" 2>"$T/err"
}
tree_of() { (cd "$H" && find . | LC_ALL=C sort); }
mode_of() { python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$1"; }
plist_field() { python3 -I -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); print(repr(eval(sys.argv[2], {"d": d})))' "$PLIST" "$2"; }


# --- 13a plan only changes nothing
new_home plan
before="$(tree_of)"
inst; rc=$?
t_assert_eq "plan: exit 0" 0 "$rc"
t_assert_eq "plan: nothing changed in HOME" "$before" "$(tree_of)"
t_assert_eq "plan: launchctl not called" "" "$(cat "$FAKE_STATE/launchctl.log")"
t_check "plan: tells how to apply" grep -q -- '--apply' "$T/out"

# --- arguments and platform
inst --bogus; rc=$?
t_assert_eq "unknown argument: exit 2" 2 "$rc"
inst --apply extra; rc=$?
t_assert_eq "extra argument: exit 2" 2 "$rc"
new_home linux
before="$(tree_of)"
FAKE_UNAME=Linux inst --apply; rc=$?
t_assert_eq "not macOS (apply): stops with 3" 3 "$rc"
FAKE_UNAME=Linux inst; rc=$?
t_assert_eq "not macOS (plan): stops with 3" 3 "$rc"
t_assert_eq "not macOS: nothing changed" "$before" "$(tree_of)"

# --- prerequisites missing: stop before changing anything
new_home missing
before="$(tree_of)"
NOTIFY_CLI_FOR_TEST="$T/does-not-exist" inst --apply; rc=$?
t_assert_eq "no notify CLI: exit 4" 4 "$rc"
t_assert_eq "no notify CLI: nothing changed" "$before" "$(tree_of)"
t_assert_eq "no notify CLI: launchctl not called" "" "$(cat "$FAKE_STATE/launchctl.log")"

# --- 13b apply
new_home apply
inst --apply; rc=$?
t_assert_eq "apply: exit 0" 0 "$rc"
t_check "apply: copy placed" [ -f "$COPY" ]
t_check "apply: copy equals the source" cmp -s "$COPY" "$ROOT/scripts/operator-local/mac-watch.py"
t_assert_eq "apply: copy mode" 700 "$(mode_of "$COPY")"
t_assert_eq "apply: copy dir mode" 700 "$(mode_of "$H/$CONFIG_REL/scripts")"
t_check "apply: plist written" [ -f "$PLIST" ]
t_assert_eq "plist: Label" "'$LABEL'" "$(plist_field x "d['Label']")"
t_assert_eq "plist: StartInterval" 900 "$(plist_field x "d['StartInterval']")"
t_assert_eq "plist: RunAtLoad" True "$(plist_field x "d['RunAtLoad']")"
t_assert_eq "plist: env is FY_LIVE only" "{'FY_LIVE': '1'}" "$(plist_field x "d['EnvironmentVariables']")"
t_assert_eq "plist: no KeepAlive" False "$(plist_field x "'KeepAlive' in d")"
t_assert_eq "plist: stdout to /dev/null" "('/dev/null', '/dev/null')" "$(plist_field x "(d['StandardOutPath'], d['StandardErrorPath'])")"
t_assert_eq "plist: arguments after python" "['-I', '$COPY', 'run', '--notify-cli', '$FAKE_NOTIFY']" "$(plist_field x "d['ProgramArguments'][1:]")"
t_assert_eq "plist: python is an absolute executable" yes "$(python3 -I -c 'import plistlib,sys,os; p=plistlib.load(open(sys.argv[1],"rb"))["ProgramArguments"][0]; print("yes" if os.path.isabs(p) and os.access(p, os.X_OK) else "no")' "$PLIST")"
t_check "apply: bootstrapped the plist" grep -q "^bootstrap gui/$(id -u) $PLIST\$" "$FAKE_STATE/launchctl.log"
t_check "apply: plist linted" grep -q "^-lint $PLIST\$" "$FAKE_STATE/plutil.log"

# --- 2nd apply replaces, not duplicates
inst --apply; rc=$?
t_assert_eq "apply twice: exit 0" 0 "$rc"
t_assert_eq "apply twice: bootout then bootstrap" "bootout bootstrap" "$(grep -E '^(bootout|bootstrap)' "$FAKE_STATE/launchctl.log" | sed -n '2,3p' | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//')"
t_check "apply twice: registered" [ -f "$FAKE_STATE/registered" ]

# --- bootstrap failure is reported, never silent
new_home bootfail
FAKE_BOOTSTRAP_FAIL=1 inst --apply; rc=$?
t_assert_eq "bootstrap fails: exit 5" 5 "$rc"
t_check "bootstrap fails: says it is not registered" grep -q '登録されていません' "$T/err"

# --- --test-notice
new_home notice
inst --test-notice; rc=$?
t_assert_eq "test-notice without install: stops (4)" 4 "$rc"
inst --apply
rm -f "$FAKE_STATE/notify-input.json"
inst --test-notice; rc=$?
t_assert_eq "test-notice with install: exit 0" 0 "$rc"
t_check "test-notice: the title reached the notify CLI" grep -q '試しの知らせ（Mac の見張り）' "$FAKE_STATE/notify-input.json"
t_check "test-notice: project is Metal" grep -q '"project": "Metal"' "$FAKE_STATE/notify-input.json"
t_check "test-notice: logged" [ -f "$H/$STATE_REL/watch.log" ]

# --- 13c uninstall: only ours go; others stay; twice is fine
new_home uninstall
inst --apply
mkdir -p "$H/$STATE_REL"
: >"$H/$STATE_REL/state.json"; : >"$H/$STATE_REL/watch.log"; : >"$H/$STATE_REL/other.txt"
: >"$H/$CONFIG_REL/scripts/keep-me.sh"
: >"$H/Library/LaunchAgents/com.example.other.plist"
inst --uninstall; rc=$?
t_assert_eq "uninstall: exit 0" 0 "$rc"
t_check "uninstall: our files are gone" none_exist "$PLIST" "$COPY" "$H/$STATE_REL/state.json" "$H/$STATE_REL/watch.log"
t_check "uninstall: other files stay" all_exist "$H/$STATE_REL/other.txt" "$H/$CONFIG_REL/scripts/keep-me.sh" "$H/Library/LaunchAgents/com.example.other.plist"
t_assert_eq "uninstall: unregistered" no "$([ -f "$FAKE_STATE/registered" ] && echo yes || echo no)"
inst --uninstall; rc=$?
t_assert_eq "uninstall twice: exit 0" 0 "$rc"
rm -f "$H/$STATE_REL/other.txt"
inst --uninstall
t_check "uninstall: empty state dir removed" [ ! -d "$H/$STATE_REL" ]
t_assert_eq "uninstall: bootout only while registered" 1 "$(grep -c '^bootout' "$FAKE_STATE/launchctl.log")"

# --- uninstall with a registration that will not go
new_home sticky
inst --apply
FAKE_BOOTOUT_STICKY=1 inst --uninstall; rc=$?
t_assert_eq "sticky registration: exit 5" 5 "$rc"
t_check "sticky registration: files are not removed" all_exist "$PLIST" "$COPY"
FAKE_BOOTOUT_STICKY=1 inst --apply; rc=$?
t_assert_eq "sticky registration: apply also stops (5)" 5 "$rc"

# --- bootout can return before the job is gone: wait 2 s, up to 5 times, then give up
new_home lag
inst --apply
FAKE_BOOTOUT_LAG=3 inst --apply; rc=$?
t_assert_eq "lagging bootout: apply waits and succeeds" 0 "$rc"
t_assert_eq "lagging bootout: waited 3 times, 2 s each" "2 2 2" "$(tr '\n' ' ' <"$FAKE_STATE/sleep.log" | sed 's/ $//')"
rm -f "$FAKE_STATE/sleep.log"
FAKE_BOOTOUT_LAG=3 inst --uninstall; rc=$?
t_assert_eq "lagging bootout: uninstall waits and succeeds" 0 "$rc"
t_check "lagging bootout: uninstall removed the files" none_exist "$PLIST" "$COPY"
new_home lagmax
inst --apply
rm -f "$FAKE_STATE/sleep.log"
FAKE_BOOTOUT_LAG=5 inst --uninstall; rc=$?
t_assert_eq "lag of 5: still within the wait" 0 "$rc"
t_assert_eq "lag of 5: waited 5 times" 5 "$(wc -l <"$FAKE_STATE/sleep.log" | tr -d ' ')"
new_home forever
inst --apply
rm -f "$FAKE_STATE/sleep.log"
FAKE_BOOTOUT_STICKY=1 inst --uninstall; rc=$?
t_assert_eq "never going: uninstall gives up (5)" 5 "$rc"
t_assert_eq "never going: waited exactly 5 times" 5 "$(wc -l <"$FAKE_STATE/sleep.log" | tr -d ' ')"
t_check "never going: files are not removed" all_exist "$PLIST" "$COPY"
FAKE_BOOTOUT_LAG=6 inst --uninstall; rc=$?
t_assert_eq "lag of 6: gives up (5)" 5 "$rc"
t_check "lag of 6: files are not removed" all_exist "$PLIST" "$COPY"
t_assert_eq "no wait when nothing was registered" 0 "$( { rm -f "$FAKE_STATE/registered" "$FAKE_STATE/sleep.log"; inst --uninstall; [ -f "$FAKE_STATE/sleep.log" ] && wc -l <"$FAKE_STATE/sleep.log" | tr -d ' ' || echo 0; } )"

# --- never a recursive delete, never another launchd job
if grep -nE 'rm +-[a-zA-Z]*[rR]' "$INSTALL" >/dev/null; then t_fail "installer has no recursive rm"; else t_pass "installer has no recursive rm"; fi
t_assert_eq "no launchctl call names another label" 0 "$(grep -E '^(bootstrap|bootout|print)' "$FAKE_STATE/launchctl.log" | grep -vc "$LABEL")"

t_summary install-mac-watch
