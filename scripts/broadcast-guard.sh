#!/usr/bin/env bash
# broadcast-guard.sh — PreToolUse hook enforcing Constitution v0.3 PRIME DIRECTIVE.
#
# CHAIN: none — this script does not broadcast; it intercepts and gates
#        broadcast-capable command shapes before Bash execution.
# PRIME_DIRECTIVE: TESTNET-FIRST — this script is the tier-1 mechanical
#                  enforcement of docs/CONSTITUTION.md PRIME DIRECTIVE.
#
# Contract (Claude Code PreToolUse hook):
#   - stdin: JSON with .tool_name and .tool_input
#   - exit 0: allow the tool call
#   - exit 2: block the tool call; stderr is fed back to Claude.
#     (Claude Code PreToolUse semantics: ONLY exit 2 blocks. Any other
#     non-zero exit is a NON-blocking error and the tool call proceeds —
#     the original exit-1 implementation therefore never blocked anything
#     in a live session, discovered 2026-07-06 by controlled probe.)
#
# Behavior:
#   1. Read JSON from stdin.
#   2. If tool_name != "Bash", allow (exit 0).
#   3. Extract .tool_input.command.
#   4. Scan for broadcast-capable command shapes (proton action /
#      transaction / transaction:push, cleos push_transaction, curl/wget
#      hitting push_transaction / send_transaction / issueTx /
#      eth_sendRawTransaction / /ext/bc/[XPC]/ / the bare AvalancheGo
#      aliases /ext/P and /ext/X, metalgo IssueTx).
#   5. If none match, allow.
#   6. If a match is found, it is a RAW direct broadcast (see the block
#      comment below) and is refused UNCONDITIONALLY — an operator token
#      does NOT override it. The only exception is the sanctioned wrapper
#      bin/safe-broadcast, which sets FYD_SAFE_BROADCAST=1; that path still
#      requires a fresh, chain-bound operator token (R16 — see the
#      bin/safe-broadcast usage header for the token-binding ritual).
#   7. On the sanctioned-path allow, append (timestamp, invoker, tool_name,
#      command) to the audit log for tier-4 cross-check.
#
# Environment overrides:
#   FYD_BROADCAST_TOKEN_FILE  — replaces the token path (tests). Without it the
#                               token is <login home>/${FYD_BROADCAST_TOKEN_REL}
#                               (the 700 transition work dir), resolved from the
#                               same names as the script that writes it. This hook
#                               does not receive the env of the command it guards,
#                               so the place must be one fixed name. If it cannot
#                               be resolved the guard treats the token as absent
#                               (fails closed); it never creates the dir.
#   FYD_BROADCAST_TOKEN_TTL   — default 300 (seconds)
#   FYD_BROADCAST_AUDIT_LOG   — default /var/log/fyd-broadcast-audit.log;
#                               if not writable, falls back to
#                               $HOME/.config/metal.freedom-yield.com/backup/.fyd-broadcast-audit.log
#                               (/tmp/.fyd-broadcast-audit.log when HOME is empty)
#   FYD_SAFE_BROADCAST        — set to "1" by bin/safe-broadcast to mark the
#                               sanctioned broadcast pathway. Never set this
#                               by hand to bypass the guard.
#
# See:
#   docs/CONSTITUTION.md PRIME DIRECTIVE
#   memory/project_broadcast_enforcement_gate_plan.md (tier design)
#   memory/feedback_no_unauthorized_broadcast.md (trigger event)

set -u

TOKEN_TTL="${FYD_BROADCAST_TOKEN_TTL:-300}"
AUDIT_LOG_PRIMARY="${FYD_BROADCAST_AUDIT_LOG:-/var/log/fyd-broadcast-audit.log}"
# The fallback's name comes from the one definition file. A missing file
# must not abort this hook under `set -u` (any exit but 2 lets the tool call
# through), so an unread name is empty: the log write then fails and warns,
# exactly as for any other unwritable log.
# shellcheck source=scripts/lib/operator-paths.sh
. "$(dirname "$0")/lib/operator-paths.sh" 2>/dev/null || true
if [ -n "${HOME:-}" ]; then
	AUDIT_LOG_FALLBACK="${HOME}/${FYD_BROADCAST_AUDIT_LOG_REL:-}"
else
	AUDIT_LOG_FALLBACK="/tmp/${FYD_BROADCAST_AUDIT_LOG_BASENAME:-}"
fi

INPUT="$(cat)"

# jq is required for reliable JSON parsing. If jq is unavailable, we fail
# closed (= block) because a guard that cannot parse is a broken guard,
# and a broken guard MUST NOT default to allow.
if ! command -v jq >/dev/null 2>&1; then
	printf '=== PRIME_DIRECTIVE_VIOLATION ===\nbroadcast-guard: jq not found; guard cannot parse tool input; failing closed.\n' >&2
	exit 2
fi

TOOL_NAME="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)"
if [ "$TOOL_NAME" != "Bash" ]; then
	# Not a shell command; nothing to guard.
	exit 0
fi

CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)"
if [ -z "$CMD" ]; then
	# Empty command; nothing to guard.
	exit 0
fi

# Broadcast-shape detection. Patterns are ERE; each must match a plausible
# invocation form of the corresponding tool. Kept intentionally broad —
# false positives are recoverable (operator uses bin/safe-broadcast),
# false negatives are the exact class of failure that motivated this
# script's existence.
BROADCAST_PATTERNS=(
	'proton[[:space:]]+action[[:space:]]'
	'proton[[:space:]]+transaction([[:space:]]|:push)'
	# cleos push action / push transaction / push_transaction / push_transactions
	# ERE `[[:space:]_]` catches both space and underscore joiners.
	'cleos[[:space:]]+.*push[[:space:]_]+(action|transaction)'
	'(curl|wget)[[:space:]]+.*push_transaction'
	# Antelope send_transaction / send_transaction2 (Leap's newer broadcast
	# RPC, replacing the deprecated push_transaction on some node builds).
	'(curl|wget)[[:space:]]+.*send_transaction'
	'(curl|wget)[[:space:]]+.*issueTx'
	'(curl|wget)[[:space:]]+.*eth_sendRawTransaction'
	'(curl|wget)[[:space:]]+.*/ext/bc/[XPC]'
	# AvalancheGo also exposes the P-chain and X-chain APIs at the bare
	# alias paths /ext/P and /ext/X (in addition to /ext/bc/[XP] above).
	# Boundary-checked so it doesn't false-positive on unrelated paths that
	# merely start with "P"/"X" (e.g. /ext/Platform).
	'(curl|wget)[[:space:]]+.*/ext/[XP]([^[:alnum:]]|$)'
	'metalgo[[:space:]]+.*IssueTx'
)

MATCHED_PATTERN=""
for pat in "${BROADCAST_PATTERNS[@]}"; do
	if printf '%s' "$CMD" | grep -qE "$pat"; then
		MATCHED_PATTERN="$pat"
		break
	fi
done

if [ -z "$MATCHED_PATTERN" ]; then
	# No broadcast shape detected; allow.
	exit 0
fi

# A broadcast-capable shape was detected.
#
# Reaching this point ALWAYS means a raw, direct broadcast invocation. The
# sanctioned wrapper bin/safe-broadcast is invoked as `bin/safe-broadcast ...`
# (which matches none of the BROADCAST_PATTERNS above) and its internal
# `proton transaction:push` call is a subprocess that the PreToolUse hook
# never sees. So a match here is a command about to broadcast WITHOUT the
# tier-2 four-gate check — the exact accident class this guard exists to stop
# (see memory/feedback_no_unauthorized_broadcast.md).
#
# Therefore a raw call is refused UNCONDITIONALLY. An operator token does NOT
# override it: the token proves authorization intent, not that gate 1
# (testnet-first), gate 3 (chain match), and gate 4 (dry-run) were satisfied —
# only bin/safe-broadcast verifies those. The sole exception is the sanctioned
# wrapper itself, which exports FYD_SAFE_BROADCAST=1 before it calls proton;
# on that path the four gates already ran, and we still require a fresh
# operator token below as defense in depth.

if [ "${FYD_SAFE_BROADCAST:-}" != "1" ]; then
	cat >&2 <<EOF
=== PRIME_DIRECTIVE_VIOLATION ===
Raw broadcast-capable command detected — blocked unconditionally.

Detected shape: $MATCHED_PATTERN

All broadcasts MUST go through bin/safe-broadcast, which enforces the four
PRIME DIRECTIVE gates (testnet-first / per-invocation authorization /
pre-flight chain match / dry-run). A raw broadcast (e.g. \`proton
transaction:push\`) bypasses gates 1, 3, and 4 and is refused here even if a
fresh operator token exists — the token alone does not prove the gates ran.

To broadcast, invoke the sanctioned wrapper:
  bin/safe-broadcast --tx=<file> --chain=<testnet-a|mainnet-a> ...

This block is enforced by scripts/broadcast-guard.sh, the tier-1 mechanical
implementation of docs/CONSTITUTION.md PRIME DIRECTIVE. Do not disable the
guard or rewrite the call to evade it; use bin/safe-broadcast.
EOF
	exit 2
fi

# --- sanctioned wrapper context (FYD_SAFE_BROADCAST=1) ---
# The four gates already ran inside bin/safe-broadcast. Re-verify a fresh
# operator token (tier-2 gate 2) as defense in depth before allowing.

# The token's place comes from the same names as the script that writes it
# (scripts/lib/operator-paths.sh, scripts/lib/transition-work-dir.sh). It is
# resolved only here, on the sanctioned path, so every other command costs
# nothing new. Any unread name or unresolvable login home leaves TOKEN_FILE
# empty, and an empty token path is refused (no token means no broadcast);
# nothing is created here.
# shellcheck source=scripts/lib/transition-work-dir.sh
. "$(dirname "$0")/lib/transition-work-dir.sh" 2>/dev/null || true
TOKEN_FILE="${FYD_BROADCAST_TOKEN_FILE:-}"
if [ -z "$TOKEN_FILE" ] && [ "${FTW_LOADED:-0}" = "1" ] && [ -n "${FYD_BROADCAST_TOKEN_REL:-}" ]; then
	TOKEN_WORK_DIR="$(fyd_resolve_transition_work_dir 2>/dev/null)" || TOKEN_WORK_DIR=""
	if [ -n "$TOKEN_WORK_DIR" ]; then
		TOKEN_FILE="${TOKEN_WORK_DIR}/${FYD_BROADCAST_TOKEN_REL##*/}"
	fi
fi

if [ -z "$TOKEN_FILE" ]; then
	printf '=== PRIME_DIRECTIVE_VIOLATION ===\nbroadcast-guard: safe-broadcast context but the operator token path could not be resolved (login home or names unreadable); failing closed.\n' >&2
	exit 2
fi

if [ ! -f "$TOKEN_FILE" ]; then
	printf '=== PRIME_DIRECTIVE_VIOLATION ===\nbroadcast-guard: safe-broadcast context but operator token missing (%s); failing closed.\n' "$TOKEN_FILE" >&2
	exit 2
fi

# Portable mtime read: try GNU stat, then BSD stat.
TOKEN_MTIME=""
if TOKEN_MTIME="$(stat -c %Y "$TOKEN_FILE" 2>/dev/null)"; then
	:
elif TOKEN_MTIME="$(stat -f %m "$TOKEN_FILE" 2>/dev/null)"; then
	:
else
	printf '=== PRIME_DIRECTIVE_VIOLATION ===\nbroadcast-guard: cannot stat token file %s; failing closed.\n' "$TOKEN_FILE" >&2
	exit 2
fi

NOW="$(date +%s)"
AGE="$((NOW - TOKEN_MTIME))"

if [ "$AGE" -ge "$TOKEN_TTL" ]; then
	printf '=== PRIME_DIRECTIVE_VIOLATION ===\nbroadcast-guard: safe-broadcast context but operator token expired (%ss >= %ss max); failing closed.\n' "$AGE" "$TOKEN_TTL" >&2
	exit 2
fi

# R16 hardening: a fresh token is no longer sufficient on its own — it must
# also be BOUND (a JSON object with a non-empty "chain" field), not merely a
# bare/empty file created by `touch`. This is defense in depth ON TOP OF the
# freshness check above: a fresh-but-unbound token no longer satisfies this
# layer. Rationale: a token touched for one broadcast context must not be
# silently reusable, within its TTL, to authorize an unrelated one (e.g. a
# testnet token reused for a mainnet broadcast) — see bin/safe-broadcast,
# which is the AUTHORITATIVE enforcer of the chain/content match against
# --chain= (this hook cannot see which chain was targeted from the command
# text alone, since chain selection happens via a separate `proton
# chain:set` call inside the wrapper before the broadcast call is issued;
# on the legitimate path bin/safe-broadcast has already verified the match
# before this hook is ever reached). jq is already confirmed present above.
TOKEN_BOUND_CHAIN="$(jq -r '.chain // empty' "$TOKEN_FILE" 2>/dev/null)"
if [ -z "$TOKEN_BOUND_CHAIN" ]; then
	printf '=== PRIME_DIRECTIVE_VIOLATION ===\nbroadcast-guard: operator token is not chain-bound (legacy/bare token); failing closed (R16). Use the chain-bound token ritual documented in the bin/safe-broadcast usage header.\n' >&2
	exit 2
fi

# Sanctioned path with a fresh, bound token. Log the authorized broadcast
# for tier-4 cross-check.
TS="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
INVOKER="${USER:-unknown}"
# Truncate command to 800 chars to keep log lines bounded; secrets in
# broadcast commands would be a separate violation caught elsewhere.
CMD_SNIP="$(printf '%s' "$CMD" | tr '\n\t' '  ' | cut -c1-800)"
LOG_LINE="$(printf '%s\tinvoker=%s\ttool=%s\tpattern=%s\tcmd=%s' \
	"$TS" "$INVOKER" "$TOOL_NAME" "$MATCHED_PATTERN" "$CMD_SNIP")"

AUDIT_TARGET="$AUDIT_LOG_PRIMARY"
# If primary is not writable (typical on Mac where /var/log needs sudo),
# fall back to $HOME/.config/metal.freedom-yield.com/backup/.fyd-broadcast-audit.log. Never suppress.
if ! ( : >> "$AUDIT_TARGET" ) 2>/dev/null; then
	AUDIT_TARGET="$AUDIT_LOG_FALLBACK"
fi

if ! printf '%s\n' "$LOG_LINE" >> "$AUDIT_TARGET" 2>/dev/null; then
	# Log write failure is itself a red flag. Warn but do not block —
	# operator has already authorized; blocking at this point would be
	# a new class of surprise. Emit to stderr so it surfaces.
	printf 'broadcast-guard: WARNING failed to write audit log to %s\n' "$AUDIT_TARGET" >&2
fi

exit 0
