#!/usr/bin/env bash
# scripts/operator-local/install-mac-watch.sh — put the Mac watch under launchd, or take it off again.
# CHAIN: none.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe. No network, no broadcast, no AI call, no key.
#
# MUST NOT BE RUN ON VALIDATOR HOST OR WEB HOST. Operator's local Mac only.
#
# Usage: install-mac-watch.sh                 print the plan only; change nothing
#        install-mac-watch.sh --apply         copy mac-watch.py, write the plist, register with launchd
#        install-mac-watch.sh --uninstall     unregister, then remove exactly the files this script placed
#        install-mac-watch.sh --test-notice   send ONE test notice through the installed copy (FY_LIVE=1)
# Env: NOTIFY_CLI (default $HOME/htdocs/00_INFRA_TOOLS/notify/bin/notify)
# Exit: 0 ok / 2 unknown argument / 3 not macOS / 4 prerequisite missing (nothing changed)
#       / 5 launchd registration failed or still present / other: the failing step's status.
# Where to connect: the plist runs the installed copy every 900 s (RunAtLoad). Re-run --apply after a fix.
# How to remove: --uninstall (never uses a recursive delete; only the named files and an empty state dir).

# --- definition table
MAC_WATCH_LABEL='com.freedom-yield.metal.mac-watch'
MAC_WATCH_INTERVAL_SECONDS=900
MAC_WATCH_PYTHON_PREFERRED='/opt/homebrew/bin/python3'
MAC_WATCH_CURL='/usr/bin/curl'
MAC_WATCH_SOURCE_NAME='mac-watch.py'
MAC_WATCH_COPY_DIR_MODE=700
MAC_WATCH_UNREGISTER_WAIT_SECONDS=2
MAC_WATCH_UNREGISTER_WAIT_TRIES=5
MAC_WATCH_STATE_DIR_REL='.local/state/metal.freedom-yield.com/mac-watch'
MAC_WATCH_STATE_FILES='state.json state.json.tmp watch.log watch.log.1'
MAC_WATCH_NOTIFY_CLI_REL='htdocs/00_INFRA_TOOLS/notify/bin/notify'
MAC_WATCH_OPERATOR_PATHS_LIB_REL='../lib/operator-paths.sh'

set -uo pipefail
umask 077

# shellcheck source=scripts/lib/operator-paths.sh
# shellcheck source-path=SCRIPTDIR/../..
. "$(dirname "$0")/$MAC_WATCH_OPERATOR_PATHS_LIB_REL" || exit 4

SOURCE_FILE="$(dirname "$0")/$MAC_WATCH_SOURCE_NAME"
COPY_DIR="$HOME/$FYD_PROJECT_CONFIG_REL/scripts"
COPY_FILE="$COPY_DIR/$MAC_WATCH_SOURCE_NAME"
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_FILE="$PLIST_DIR/$MAC_WATCH_LABEL.plist"
STATE_DIR="$HOME/$MAC_WATCH_STATE_DIR_REL"
NOTIFY_CLI_PATH="${NOTIFY_CLI:-$HOME/$MAC_WATCH_NOTIFY_CLI_REL}"

mac_watch_say() { printf '%s\n' "$*"; }
mac_watch_die() { local code=$1; shift; printf '%s\n' "$*" >&2; exit "$code"; }

# mac_watch_python — prints the python to use: the preferred absolute path, else whatever python3 is on PATH.
mac_watch_python() {
  if [ -x "$MAC_WATCH_PYTHON_PREFERRED" ]; then
    printf '%s' "$MAC_WATCH_PYTHON_PREFERRED"
  else
    command -v python3
  fi
}

mac_watch_is_registered() {
  launchctl print "gui/$(id -u)/$MAC_WATCH_LABEL" >/dev/null 2>&1
}

# mac_watch_unregister — bootout if registered; 0 when no registration remains (waits up to 5 x 2 s).
mac_watch_unregister() {
  if mac_watch_is_registered; then
    launchctl bootout "gui/$(id -u)/$MAC_WATCH_LABEL" >/dev/null 2>&1 || true
  fi
  # bootout can return before a running job is gone: wait, then look again.
  local waited=0
  while mac_watch_is_registered; do
    [ "$waited" -lt "$MAC_WATCH_UNREGISTER_WAIT_TRIES" ] || return 1
    sleep "$MAC_WATCH_UNREGISTER_WAIT_SECONDS"
    waited=$((waited + 1))
  done
  return 0
}

mac_watch_print_plan() {
  mac_watch_say "Plan only (nothing is changed). With --apply this would:"
  mac_watch_say "  1. copy $MAC_WATCH_SOURCE_NAME to ~/$FYD_PROJECT_CONFIG_REL/scripts/$MAC_WATCH_SOURCE_NAME (mode 700)"
  mac_watch_say "  2. write ~/Library/LaunchAgents/$MAC_WATCH_LABEL.plist (every $MAC_WATCH_INTERVAL_SECONDS s, RunAtLoad, FY_LIVE=1)"
  mac_watch_say "  3. register it with launchd (gui/<uid>); an existing registration is replaced"
  mac_watch_say "State and log: ~/$MAC_WATCH_STATE_DIR_REL/ (watch.log is the thing to read when in doubt)."
}

# mac_watch_check_prerequisites <python> — exits 4 (nothing changed) when something is missing.
mac_watch_check_prerequisites() {
  [ -n "$1" ] && [ -x "$1" ] || mac_watch_die 4 "python3 not found; nothing was changed."
  [ -f "$NOTIFY_CLI_PATH" ] || mac_watch_die 4 "notify CLI not found ($NOTIFY_CLI_PATH); nothing was changed."
  [ -x "$MAC_WATCH_CURL" ] || mac_watch_die 4 "$MAC_WATCH_CURL not found; nothing was changed."
  [ -f "$SOURCE_FILE" ] || mac_watch_die 4 "$MAC_WATCH_SOURCE_NAME not found next to this script; nothing was changed."
}

# mac_watch_write_plist <python> <target> — builds the plist with plistlib.
mac_watch_write_plist() {
  "$1" -I -c '
import plistlib, sys
label, interval, python, copy, cli, target = sys.argv[1:7]
plist = {
    "Label": label,
    "ProgramArguments": [python, "-I", copy, "run", "--notify-cli", cli],
    "StartInterval": int(interval),
    "RunAtLoad": True,
    "EnvironmentVariables": {"FY_LIVE": "1"},
    "StandardOutPath": "/dev/null",
    "StandardErrorPath": "/dev/null",
}
with open(target, "wb") as handle:
    plistlib.dump(plist, handle)
' "$MAC_WATCH_LABEL" "$MAC_WATCH_INTERVAL_SECONDS" "$1" "$COPY_FILE" "$NOTIFY_CLI_PATH" "$2"
}

# mac_watch_place_copy / mac_watch_place_plist — write next to the target, then rename into place.
mac_watch_place_copy() {
  cp "$SOURCE_FILE" "$COPY_FILE.new" || return 1
  chmod 700 "$COPY_FILE.new" || return 1
  mv -f "$COPY_FILE.new" "$COPY_FILE"
}

mac_watch_place_plist() {
  mac_watch_write_plist "$1" "$PLIST_FILE.new" || return 1
  mv -f "$PLIST_FILE.new" "$PLIST_FILE"
}

mac_watch_apply() {
  local python
  python="$(mac_watch_python)"
  mac_watch_check_prerequisites "$python"
  mkdir -p "$COPY_DIR" "$PLIST_DIR" || mac_watch_die 1 "cannot create the install dirs."
  chmod "$MAC_WATCH_COPY_DIR_MODE" "$COPY_DIR" || mac_watch_die 1 "cannot set the mode of $COPY_DIR."
  mac_watch_unregister || mac_watch_die 5 "the old registration could not be removed; nothing was replaced."
  if ! mac_watch_place_copy; then mac_watch_die 1 "cannot place the script copy."; fi
  if ! mac_watch_place_plist "$python"; then mac_watch_die 1 "cannot write the plist."; fi
  if command -v plutil >/dev/null 2>&1; then
    plutil -lint "$PLIST_FILE" >/dev/null || mac_watch_die 1 "the plist did not pass plutil -lint."
  fi
  if ! launchctl bootstrap "gui/$(id -u)" "$PLIST_FILE" >/dev/null 2>&1; then
    mac_watch_die 5 "登録されていません (launchctl bootstrap が失敗しました)。写しと plist は置いてあります。"
  fi
  mac_watch_say "Registered $MAC_WATCH_LABEL (every $MAC_WATCH_INTERVAL_SECONDS s). Log: ~/$MAC_WATCH_STATE_DIR_REL/watch.log"
}

mac_watch_uninstall() {
  local name
  mac_watch_unregister || mac_watch_die 5 "the launchd registration is still present; no file was removed."
  rm -f -- "$PLIST_FILE" "$COPY_FILE" "$COPY_FILE.new" "$PLIST_FILE.new"
  for name in $MAC_WATCH_STATE_FILES; do
    rm -f -- "$STATE_DIR/$name"
  done
  rmdir "$STATE_DIR" 2>/dev/null || true
  mac_watch_say "Removed the registration and the files this script placed."
}

mac_watch_test_notice() {
  local python
  [ -f "$COPY_FILE" ] || mac_watch_die 4 "the installed copy is missing; run --apply first."
  python="$(mac_watch_python)"
  [ -n "$python" ] || mac_watch_die 4 "python3 not found."
  FY_LIVE=1 "$python" -I "$COPY_FILE" test-notice --notify-cli "$NOTIFY_CLI_PATH"
}

mac_watch_main() {
  local mode=plan
  case "${1:-}" in
    '') mode=plan ;;
    --apply) mode=apply ;;
    --uninstall) mode=uninstall ;;
    --test-notice) mode=test_notice ;;
    *) mac_watch_die 2 "unknown argument: $1" ;;
  esac
  [ "$#" -le 1 ] || mac_watch_die 2 "too many arguments"
  [ "$(uname -s)" = Darwin ] || mac_watch_die 3 "this script is for the operator's Mac only (not macOS)."
  case "$mode" in
    plan) mac_watch_print_plan ;;
    apply) mac_watch_apply ;;
    uninstall) mac_watch_uninstall ;;
    test_notice) mac_watch_test_notice ;;
  esac
}

mac_watch_main "$@"
