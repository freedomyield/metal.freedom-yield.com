#!/usr/bin/env bash
# scripts/lib/keystore-unlock-probe.sh — answers one question: is the proton
# keystore of the CURRENT $HOME unlocked right now?
#
# CHAIN: none — READ ONLY. It runs `proton key:list` (a read) under a time
#        limit with stdin closed. It never signs, pushes, unlocks or locks.
#
# Sourced, never executed. It does not assume `set -e`: a caller under
# `set -euo pipefail` gets rc 1 back and keeps running. It never changes HOME;
# the caller scopes HOME to the project keystore (Constitution §3.5).
#
# ksp_keystore_is_unlocked
#   rc 0  unlocked — and ONLY when every condition holds at once: `timeout` and
#         `proton` exist, `key:list` ended rc 0 inside the limit, its stdout
#         shows at least one public key, and the word KSP_PROMPT_WORD is in
#         neither stdout nor stderr (any case). stdout: the key count (decimal).
#   rc 1  anything else (locked, timed out, no keys, a prompt, a tool missing,
#         a temp file that could not be made — "unknown" is "not unlocked").
#         stderr: one line "keystore-unlock-probe: <reason>".
#   The reason lines are informational; the answer is the single `if` below.

# ---- definitions (the only place these values are written) -------------------
KSP_TIMEOUT_SECONDS=15
KSP_PROMPT_WORD=password
KSP_PUBKEY_PATTERN='(PUB_K1_|EOS)[1-9A-HJ-NP-Za-km-z]+'
# Where proton's stderr is held when $TMPDIR is unset. (BSD and GNU mktemp differ
# on a bare `mktemp`, so the directory is always named in the template.)
KSP_STDERR_TMPDIR_FALLBACK=/tmp

# ksp_prompt_word_seen <text> — rc 0 when KSP_PROMPT_WORD is in the text, any case.
ksp_prompt_word_seen() {
	local text_lower word_lower
	text_lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
	word_lower="$(printf '%s' "$KSP_PROMPT_WORD" | tr '[:upper:]' '[:lower:]')"
	case "$text_lower" in
		*"$word_lower"*) return 0 ;;
	esac
	return 1
}

ksp_keystore_is_unlocked() {
	local listing_rc=0 listing_stdout listing_stderr_file listing_stderr key_count
	if ! command -v timeout > /dev/null 2>&1; then
		echo "keystore-unlock-probe: timeout is not in PATH" >&2
		return 1
	fi
	if ! command -v proton > /dev/null 2>&1; then
		echo "keystore-unlock-probe: proton is not in PATH" >&2
		return 1
	fi
	listing_stderr_file="$(mktemp "${TMPDIR:-$KSP_STDERR_TMPDIR_FALLBACK}/ksp-stderr.XXXXXX")" || {
		echo "keystore-unlock-probe: a temp file could not be made" >&2
		return 1
	}
	listing_stdout="$(timeout "$KSP_TIMEOUT_SECONDS" proton key:list 2> "$listing_stderr_file" < /dev/null)" || listing_rc=$?
	listing_stderr="$(cat "$listing_stderr_file")"
	rm -f "$listing_stderr_file"
	key_count="$(printf '%s\n' "$listing_stdout" | grep -Eo "$KSP_PUBKEY_PATTERN" | wc -l | tr -d '[:space:]')" || true

	if [ "$listing_rc" -eq 0 ] && [ -n "$key_count" ] && [ "$key_count" -ge 1 ] \
		&& ! ksp_prompt_word_seen "$listing_stdout" && ! ksp_prompt_word_seen "$listing_stderr"; then
		printf '%s\n' "$key_count"
		return 0
	fi

	if [ "$listing_rc" -eq 124 ]; then
		echo "keystore-unlock-probe: key:list timed out after ${KSP_TIMEOUT_SECONDS}s" >&2
	elif [ "$listing_rc" -ne 0 ]; then
		echo "keystore-unlock-probe: key:list ended with rc ${listing_rc}" >&2
	elif ksp_prompt_word_seen "$listing_stdout" || ksp_prompt_word_seen "$listing_stderr"; then
		echo "keystore-unlock-probe: key:list printed a prompt" >&2
	else
		echo "keystore-unlock-probe: key:list showed no public key" >&2
	fi
	return 1
}

# shellcheck disable=SC2034 # read by the sourcing script (the "library was read" mark)
KSP_LOADED=1
