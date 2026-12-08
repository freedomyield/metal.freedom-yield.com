#!/usr/bin/env bash
# install-web-host-subdir-allowlist.sh — teach the web-host-side
# receive-metal-push forced-command wrapper the two allowlisted
# SUBDIRECTORY prefixes:
#
#   archive/anchor-source-<64 lowercase hex>.json
#   archive/anchor-receipt-<64 lowercase hex>.json
#   peers-history/peers-YYYY-MM-DD.json.gz
#
# CHAIN: none. PRIME_DIRECTIVE: safe (no broadcast-capable command).
#
# Motivation (2026-08-05 archive-publication audit):
#   anchor-history.jsonl publishes `archived_source_path` /
#   `archived_receipt_path` as `api/archive/anchor-source-<dag>.json` /
#   `api/archive/anchor-receipt-<tx>.json`, and peers-history-index.json's
#   entries are documented on the public data page as
#   `/api/peers-history/<filename>`. Every one of those URLs returned 404:
#   scripts/push-to-web-host.sh could only name FLAT files, and this
#   wrapper's own allowlist is likewise flat-filename-only. The sender side
#   is fixed in scripts/push-to-web-host.sh; this installer fixes the
#   receiver side. BOTH are required — either alone still yields a rejected
#   push.
#
# What it changes on the web host:
#   Inserts the repo-canonical block scripts/deploy/receive-subdir-allowlist.snippet.sh
#   at the top of <deploy_home>/bin/receive-metal-push (immediately after the
#   shebang), with @@FY_SUBDIR_ROOT@@ substituted for the wrapper's real
#   public api/ directory and @@FY_INSTALLED@@ set to "yes" — which pins that
#   destination so no environment variable reaching the forced command can
#   steer where received bytes land. The block handles only the two prefixes
#   above and exits; every other command string falls through to the
#   wrapper's existing flat-filename allowlist, untouched.
#
# Safety:
#   - Idempotent: re-running when the FY-SUBDIR-ALLOWLIST-V1 marker is
#     already present prints "already installed" and exits 0.
#   - Backs the wrapper up (receive-metal-push.bak-<timestamp>) before any
#     write, and writes through the existing inode (`cat > "$WRAPPER"`) so
#     ownership/mode/authorized_keys forced-command path are preserved.
#   - Composes the new wrapper in a temp file and refuses to install it
#     unless a syntax check with the interpreter named in the wrapper's own
#     shebang (`bash -n` or `sh -n`) accepts it AND both placeholder tokens
#     are gone.
#   - Auto-detects the destination api/ directory from the wrapper itself
#     and REFUSES on ambiguity — pass FY_WEB_API_DIR=<dir> to be explicit.
#   - Touches nothing else on the host: no other wrapper, vhost, cron, or
#     project directory.
#
# Usage (operator, once, from the Mac):
#   WEB_ADMIN_HOST=<ip-or-host> bash scripts/install-web-host-subdir-allowlist.sh
#   WEB_ADMIN_HOST=<ip-or-host> FY_WEB_API_DIR=/path/to/public/api \
#     bash scripts/install-web-host-subdir-allowlist.sh
#
# Options:
#   --dry-run        Connect + inspect + print the exact diff, write nothing.
#   --print-remote   Print the remote script this installer would execute and
#                    exit. No SSH, no WEB_ADMIN_HOST needed — this is the mode
#                    the test suite uses to verify the remote half without
#                    touching a host.
#
# Env:
#   WEB_ADMIN_HOST     required (except with --print-remote)
#   WEB_ADMIN_USER     default: root
#   WEB_ADMIN_KEY      default: $HOME/.ssh/id_rsa
#   FY_WEB_API_DIR   destination api/ dir on the web host; skips auto-detect
#
# Exit codes:
#   0  installed, already installed, or dry-run/print completed
#   2  local precondition failed (snippet missing, key unreadable, bad arg)
#   3  SSH pre-check failed
#   4  wrapper not found on the web host
#   5  refused: composed wrapper failed its shebang-appropriate syntax
#      check, or a placeholder token survived substitution
#   6  refused: destination api/ directory could not be determined
#      unambiguously (pass FY_WEB_API_DIR) or does not exist

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SNIPPET_FILE="${SNIPPET_FILE:-${REPO_ROOT}/scripts/deploy/receive-subdir-allowlist.snippet.sh}"
MARKER="FY-SUBDIR-ALLOWLIST-V1"

DRY_RUN=0
PRINT_REMOTE=0
for arg in "$@"; do
	case "$arg" in
		--dry-run)      DRY_RUN=1 ;;
		--print-remote) PRINT_REMOTE=1 ;;
		-h|--help)      sed -n '2,80p' "$0" | sed 's/^# \?//'; exit 0 ;;
		*)              echo "ERROR: unknown arg: $arg" >&2; exit 2 ;;
	esac
done

# The remote half. Kept in one place so --print-remote shows byte-for-byte
# what a real run executes.
read -r -d '' REMOTE_SCRIPT <<'REMOTE_EOF' || true
set -euo pipefail

SNIPPET_B64="${1:?internal: snippet b64 arg missing}"
DRY_RUN="${2:-0}"
API_DIR_OVERRIDE="${3:-}"
MARKER="${4:?internal: marker arg missing}"

# $5 is the wrapper-path override: it exists so the whole remote half can be
# exercised against a fixture wrapper in
# tests/install-web-host-subdir-allowlist/ without a host. Deliberately a
# POSITIONAL argument rather than an environment variable, so nothing in the
# remote environment can redirect which file gets edited — the installer
# always passes it empty and only the test suite ever passes a value.
WRAPPER_OVERRIDE="${5:-}"
WRAPPER="${WRAPPER_OVERRIDE:-/home/deploy/bin/receive-metal-push}"

if [ ! -f "$WRAPPER" ]; then
	echo "ERROR (4): wrapper not found: $WRAPPER" >&2
	exit 4
fi

echo "--- wrapper metadata ---"
ls -la "$WRAPPER"

echo
echo "--- idempotency check (marker: $MARKER) ---"
if grep -q "$MARKER" "$WRAPPER"; then
	echo "OK: subdirectory allowlist already installed — no changes needed"
	exit 0
fi

echo
echo "--- resolving destination api/ directory ---"
if [ -n "$API_DIR_OVERRIDE" ]; then
	API_DIR="$API_DIR_OVERRIDE"
	echo "using FY_WEB_API_DIR override: $API_DIR"
else
	# Resolve from the wrapper's own shell assignments, not from prose: the
	# header comments spell relative-looking paths like "/public/api/" that
	# are not real directories on this host.
	CANDIDATES="$(
		{
			sed -nE 's/^[[:space:]]*API_DIR=["'"'"']?([^"'"'"']+)["'"'"']?[[:space:]]*$/\1/p' "$WRAPPER"
			PUB="$(sed -nE 's/^[[:space:]]*PUBLIC_DIR=["'"'"']?([^"'"'"']+)["'"'"']?[[:space:]]*$/\1/p' "$WRAPPER" | head -1)"
			[ -n "$PUB" ] && printf '%s/api\n' "$PUB"
		} 2>/dev/null | sed 's|/*$||' | grep -E '^/' | sort -u || true
	)"
	# Expand a "$PUBLIC_DIR/api"-style assignment against the literal value.
	if printf '%s' "$CANDIDATES" | grep -q '\$'; then
		PUB="$(sed -nE 's/^[[:space:]]*PUBLIC_DIR=["'"'"']?([^"'"'"']+)["'"'"']?[[:space:]]*$/\1/p' "$WRAPPER" | head -1)"
		CANDIDATES="$(printf '%s\n' "$CANDIDATES" | sed "s|\\\${\{0,1\}PUBLIC_DIR}\{0,1\}|${PUB}|g" | grep -E '^/' | sort -u)"
	fi
	if [ -z "$CANDIDATES" ]; then
		CANDIDATES="$(grep -oE '/[A-Za-z0-9._/-]+/api' "$WRAPPER" | sort -u || true)"
	fi
	COUNT="$(printf '%s\n' "$CANDIDATES" | grep -c . || true)"
	if [ "$COUNT" -ne 1 ]; then
		echo "ERROR (6): could not determine the destination api/ directory unambiguously." >&2
		echo "           candidates found in $WRAPPER:" >&2
		printf '%s\n' "$CANDIDATES" | sed 's/^/             /' >&2
		echo "           re-run with FY_WEB_API_DIR=<dir> to be explicit." >&2
		exit 6
	fi
	API_DIR="$CANDIDATES"
	echo "auto-detected: $API_DIR"
fi

case "$API_DIR" in
	/*) ;;
	*)  echo "ERROR (6): api dir must be an absolute path: $API_DIR" >&2; exit 6 ;;
esac
if ! printf '%s' "$API_DIR" | grep -qE '^[A-Za-z0-9._/-]+$'; then
	echo "ERROR (6): api dir contains unexpected characters: $API_DIR" >&2
	exit 6
fi
if [ ! -d "$API_DIR" ]; then
	echo "ERROR (6): api dir does not exist on this host: $API_DIR" >&2
	exit 6
fi
# Infra rule (shared host): never write outside the tree this wrapper already
# owns. The wrapper names its own docroot, so anchor the destination to that
# prefix — an override typo must not land files in a co-tenant's docroot.
# A wrapper without a PUBLIC_DIR assignment (fixtures, older wrappers) yields
# an empty value and the check below is skipped — grep's no-match exit must
# not abort the installer under `set -euo pipefail`.
WRAPPER_PUBLIC_DIR="$(
	{
		sed -nE 's/^[[:space:]]*PUBLIC_DIR=["'"'"']?([^"'"'"']+)["'"'"']?[[:space:]]*$/\1/p' "$WRAPPER" \
			| grep -E '^/' | head -1 | sed 's|/*$||'
	} || true
)"
if [ -n "$WRAPPER_PUBLIC_DIR" ]; then
	case "$API_DIR/" in
		"$WRAPPER_PUBLIC_DIR"/*) ;;
		*)
			echo "ERROR (6): api dir is outside the tree this wrapper owns." >&2
			echo "           wrapper docroot: $WRAPPER_PUBLIC_DIR" >&2
			echo "           requested:       $API_DIR" >&2
			echo "           refusing (shared-host blast-radius rule)." >&2
			exit 6
			;;
	esac
fi

echo
echo "--- materialising snippet ---"
TMP_RAW="$(mktemp "${TMPDIR:-/tmp}/subdir-allowlist-raw.XXXXXX")"
TMP_SNIP="$(mktemp "${TMPDIR:-/tmp}/subdir-allowlist-snip.XXXXXX")"
TMP_NEW="$(mktemp "${TMPDIR:-/tmp}/subdir-allowlist-new.XXXXXX")"
trap 'rm -f "$TMP_RAW" "$TMP_SNIP" "$TMP_NEW"' EXIT
printf '%s' "$SNIPPET_B64" | base64 -d > "$TMP_RAW"
# Drop the snippet's standalone shebang — it is being embedded, not run —
# then substitute the destination root. Done with tail/sed-to-stdout rather
# than `sed -i`, whose in-place flag is spelled differently on BSD and GNU.
if head -n 1 "$TMP_RAW" | grep -q '^#!'; then
	tail -n +2 "$TMP_RAW" > "$TMP_SNIP"
else
	cat "$TMP_RAW" > "$TMP_SNIP"
fi
# @@FY_INSTALLED@@ -> yes pins the destination: the installed block ignores
# FY_SUBDIR_ROOT entirely, so no environment variable reaching the forced
# command can steer where received bytes are written.
sed -e "s|@@FY_SUBDIR_ROOT@@|${API_DIR}|g" -e 's|@@FY_INSTALLED@@|yes|g' \
	"$TMP_SNIP" > "$TMP_RAW"
cat "$TMP_RAW" > "$TMP_SNIP"
if grep -q '@@FY_SUBDIR_ROOT@@' "$TMP_SNIP" || grep -q '@@FY_INSTALLED@@' "$TMP_SNIP"; then
	echo "ERROR (5): placeholder token survived substitution — refusing to install" >&2
	exit 5
fi
if ! grep -q "$MARKER" "$TMP_SNIP"; then
	echo "ERROR (5): snippet does not carry the $MARKER marker — refusing to install" >&2
	exit 5
fi
echo "snippet ready ($(wc -l < "$TMP_SNIP") lines), root=$API_DIR"

echo
echo "--- composing new wrapper ---"
if head -n 1 "$WRAPPER" | grep -q '^#!'; then
	head -n 1 "$WRAPPER"      > "$TMP_NEW"
	cat "$TMP_SNIP"          >> "$TMP_NEW"
	tail -n +2 "$WRAPPER"    >> "$TMP_NEW"
else
	cat "$TMP_SNIP"           > "$TMP_NEW"
	cat "$WRAPPER"           >> "$TMP_NEW"
fi

# Syntax-check with the interpreter the wrapper actually declares. A
# `#!/bin/sh` wrapper on a dash-based system is not bash, and checking it
# with `bash -n` would both miss bashisms the real interpreter rejects and
# accept constructs dash cannot run. (The snippet itself is POSIX, so it
# passes either checker.)
SHEBANG="$(head -n 1 "$WRAPPER")"
case "$SHEBANG" in
	*bash*)              CHECKER=bash ;;
	*/sh|*/sh\ *|*dash*) CHECKER=sh ;;
	*)                   CHECKER=bash ;;
esac
command -v "$CHECKER" >/dev/null 2>&1 || CHECKER=bash
if ! "$CHECKER" -n "$TMP_NEW"; then
	echo "ERROR (5): composed wrapper failed ${CHECKER} -n — wrapper left untouched" >&2
	exit 5
fi
echo "composed wrapper passes ${CHECKER} -n (from shebang: ${SHEBANG})"

echo
echo "--- diff (current -> proposed) ---"
diff -u "$WRAPPER" "$TMP_NEW" || true

if [ "$DRY_RUN" = "1" ]; then
	echo
	echo "DRY-RUN: wrapper NOT modified."
	exit 0
fi

echo
echo "--- backup ---"
BAK="${WRAPPER}.bak-$(date +%Y%m%d-%H%M%S)"
cp -p "$WRAPPER" "$BAK"
ls -la "$BAK"

echo
echo "--- installing (in place, preserving inode/mode/owner) ---"
cat "$TMP_NEW" > "$WRAPPER"

echo
echo "--- verify ---"
"$CHECKER" -n "$WRAPPER" && echo "syntax OK (${CHECKER} -n)"
grep -n "$MARKER" "$WRAPPER" | head -2
ls -la "$WRAPPER"

# The receive block refuses to publish an archive it cannot validate as
# JSON, so a host with neither jq nor python3 will reject every archive push
# (peers-history .gz pushes are unaffected — gzip -t is always available).
# Surface that here rather than letting the operator discover it during a
# backfill.
echo
if command -v jq >/dev/null 2>&1; then
	echo "JSON validator present: jq"
elif command -v python3 >/dev/null 2>&1; then
	echo "JSON validator present: python3 (jq absent — fallback in use)"
else
	echo "WARNING: neither jq nor python3 is installed on this host." >&2
	echo "         archive/*.json pushes will be REFUSED (exit 6) until one exists." >&2
	echo "         Install jq, then retry the push. peers-history/*.gz is unaffected." >&2
fi

echo
echo "OK: subdirectory allowlist installed. Backup at $BAK"
REMOTE_EOF

if [ ! -r "$SNIPPET_FILE" ]; then
	echo "ERROR (2): snippet not readable: $SNIPPET_FILE" >&2
	exit 2
fi
if ! grep -q "$MARKER" "$SNIPPET_FILE"; then
	echo "ERROR (2): snippet at $SNIPPET_FILE does not carry the $MARKER marker" >&2
	exit 2
fi

if [ "$PRINT_REMOTE" -eq 1 ]; then
	printf '%s\n' "$REMOTE_SCRIPT"
	exit 0
fi

: "${WEB_ADMIN_HOST:?WEB_ADMIN_HOST env var required (web host IP or hostname)}"
WEB_ADMIN_USER="${WEB_ADMIN_USER:-root}"
WEB_ADMIN_KEY="${WEB_ADMIN_KEY:-$HOME/.ssh/id_rsa}"
FY_WEB_API_DIR="${FY_WEB_API_DIR:-}"

if [ ! -r "$WEB_ADMIN_KEY" ]; then
	echo "ERROR (2): SSH key not readable at $WEB_ADMIN_KEY (override with WEB_ADMIN_KEY=<path>)" >&2
	exit 2
fi

SNIPPET_B64="$(base64 < "$SNIPPET_FILE" | tr -d '\n')"

echo "==> web host target: ${WEB_ADMIN_USER}@${WEB_ADMIN_HOST}"
echo "==> Using SSH key:  $WEB_ADMIN_KEY"
echo "==> Snippet:        $SNIPPET_FILE"
[ "$DRY_RUN" -eq 1 ] && echo "==> Mode:           DRY-RUN (inspect + diff only)"
echo

# Pre-check the connection first so an auth failure cannot leave the
# wrapper half-touched.
if ! ssh -i "$WEB_ADMIN_KEY" -o BatchMode=yes -o ConnectTimeout=10 \
	"${WEB_ADMIN_USER}@${WEB_ADMIN_HOST}" 'exit 0' 2>&1; then
	echo "ERROR (3): SSH pre-check failed — cannot reach ${WEB_ADMIN_USER}@${WEB_ADMIN_HOST}" >&2
	exit 3
fi
echo "==> SSH pre-check OK"
echo

set +e
# ssh concatenates its command words into one string that the REMOTE shell
# re-parses, so an empty argument (FY_WEB_API_DIR is empty unless overridden)
# would vanish and shift every later positional. Quote each one for that
# second parse.
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
REMOTE_ARGS="$(shq "$SNIPPET_B64") $(shq "$DRY_RUN") $(shq "$FY_WEB_API_DIR") $(shq "$MARKER") $(shq "")"

printf '%s\n' "$REMOTE_SCRIPT" | ssh -i "$WEB_ADMIN_KEY" \
	-o BatchMode=yes -o ConnectTimeout=10 \
	"${WEB_ADMIN_USER}@${WEB_ADMIN_HOST}" \
	"bash -s -- ${REMOTE_ARGS}"
RC=$?
set -e

echo
if [ "$RC" -eq 0 ]; then
	echo "==> Done."
	echo "    Next, from the validator host:"
	echo "      bash scripts/push-to-web-host.sh archive/anchor-receipt-<64hex>.json"
	echo "      bash scripts/push-to-web-host.sh peers-history/peers-YYYY-MM-DD.json.gz"
	echo "    then verify:"
	echo "      curl -sSI https://metal.freedom-yield.com/api/archive/anchor-receipt-<64hex>.json"
else
	echo "==> Remote step returned rc=$RC (see error above); wrapper left as-is unless the log says otherwise."
	exit "$RC"
fi
