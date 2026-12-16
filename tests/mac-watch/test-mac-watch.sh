#!/usr/bin/env bash
# tests/mac-watch/test-mac-watch.sh — runs the unit tests of scripts/operator-local/mac-watch.py.
# CHAIN: none. PRIME_DIRECTIVE: TESTNET-FIRST — safe. No network, no real notify.
#
# HOME is a throwaway dir for the whole run, so a mac-watch bug that writes under "~" can only reach the
# throwaway dir (2026-12-16: an earlier version wrote to the real ~/.local/state). Afterwards the throwaway
# HOME must still be empty: anything in it means some code wrote under "~" instead of its own temp dir.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=tests/lib/tmpdir-guard.sh
. "$HERE/../lib/tmpdir-guard.sh"
T="$(tg_make_tmpdir mac-watch-home)" || { echo "FATAL: cannot create a temp dir — refusing to run" >&2; exit 1; }
trap 'tg_remove_tmpdir "$T"' EXIT
mkdir -p "$T/home" || exit 1

# -I: no user site, no cwd on the path.
HOME="$T/home" python3 -I -B "$HERE/test_mac_watch.py" -v
rc=$?

leftovers="$(find "$T/home" -mindepth 1 2>/dev/null | head -5)"
if [ -n "$leftovers" ]; then
  echo "FAIL  the tests wrote under HOME (a code path used '~' instead of its temp dir):" >&2
  printf '%s\n' "$leftovers" >&2
  exit 1
fi
echo "PASS  nothing was written under the throwaway HOME"
exit "$rc"
