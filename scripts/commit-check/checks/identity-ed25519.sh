#!/usr/bin/env bash
# scripts/commit-check/checks/identity-ed25519.sh — the operator identity manifest's
# ed25519 signature verifies. Moved from verify-identity.yml. Change: the three
# files being absent is red (the manifest is live; the old "not yet live, skip"
# condition is out of date).
#
# CHAIN: none. PRIME_DIRECTIVE: safe — verifies with the public key only.
set -eu
cd "$(dirname "$0")/../../../public"

PUB=".well-known/operator-identity.pub"
JSON="api/identity.json"
SIG="api/identity.json.sig"

missing=0
for f in "$PUB" "$JSON" "$SIG"; do
	if [ ! -f "$f" ]; then
		echo "missing: $f"
		missing=1
	fi
done
if [ "$missing" -ne 0 ]; then
	echo "identity manifest files missing: red"
	exit 1
fi

jq empty "$JSON" >/dev/null

allowed="$(mktemp "${TMPDIR:-/tmp}/allowed-signers.XXXXXX")"
trap 'rm -f "$allowed"' EXIT
printf '%s %s\n' "freedom-yield" "$(cat "$PUB")" >"$allowed"

ssh-keygen -Y verify \
	-f "$allowed" \
	-I "freedom-yield" \
	-n "freedom-yield/validator-identity" \
	-s "$SIG" <"$JSON"
