#!/usr/bin/env bash
# scripts/transition-work-dir.sh — make or empty the transition's one work dir.
# PRIME_DIRECTIVE: TESTNET-FIRST — safe (no broadcast).
# CHAIN: none — LOCAL FILES ONLY (one private dir under the project config dir).
#
# Usage:
#   transition-work-dir.sh ensure   make the dir (700) if absent; print its absolute path (1 line)
#   transition-work-dir.sh clean    remove the named transition files, then the dir
# Exit: 0 done / 1 the dir is not safe to use (symlink, not a dir, not ours, not 700),
#       an unknown file remains, or the home cannot be resolved / 2 usage error
# The names and the checks live in scripts/lib/transition-work-dir.sh.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib/transition-work-dir.sh
. "${REPO_ROOT}/scripts/lib/transition-work-dir.sh" || exit 1

if [ "$#" -ne 1 ]; then
	echo "usage: $(basename "$0") {ensure|clean}" >&2
	exit 2
fi
case "$1" in
	ensure) fyd_ensure_transition_work_dir || exit 1 ;;
	clean)  fyd_clean_transition_work_dir || exit 1 ;;
	*)      echo "usage: $(basename "$0") {ensure|clean}" >&2; exit 2 ;;
esac
