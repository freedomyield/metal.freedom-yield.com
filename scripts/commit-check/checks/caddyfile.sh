#!/usr/bin/env bash
# scripts/commit-check/checks/caddyfile.sh — the Caddyfile validates. Moved from
# validate.yml's `caddy` job: same env, same binary (copied from caddy:2-alpine
# by the Dockerfile) instead of a nested `docker run`.
#
# CHAIN: none. PRIME_DIRECTIVE: safe — `validate` loads nothing live.
set -u
cd "$(dirname "$0")/../../.." || exit 1

work="$(mktemp -d "${TMPDIR:-/tmp}/caddyfile-check.XXXXXX")" || exit 1
trap 'rm -rf "$work"' EXIT
export XDG_DATA_HOME="$work/data" XDG_CONFIG_HOME="$work/config"
export DOMAIN=metal.freedom-yield.com
export ACME_EMAIL=ci@example.com

caddy validate --config caddy/Caddyfile
