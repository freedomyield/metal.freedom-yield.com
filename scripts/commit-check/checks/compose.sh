#!/usr/bin/env bash
# scripts/commit-check/checks/compose.sh — the five docker compose file sets
# render. Moved from validate.yml's `compose` job (same sets, same env). Needs
# only the docker CLI and its compose plugin; no daemon.
#
# CHAIN: none. PRIME_DIRECTIVE: safe — `config` only reads.
set -u
cd "$(dirname "$0")/../../.." || exit 1

export ACME_EMAIL=ci@example.com
export DOMAIN=metal.freedom-yield.com
export METAL_NETWORK=tahoe
export METAL_PUBLIC_IP=192.0.2.1

fail=0
run_config() { # <label> <compose args...>
	local label="$1"
	shift
	if docker compose "$@" config --quiet; then
		echo "ok: $label"
	else
		echo "FAILED: $label"
		fail=1
	fi
}

run_config "site dev (override)" -f docker-compose.yml -f docker-compose.override.yml
run_config "site prod" -f docker-compose.yml -f docker-compose.prod.yml
run_config "site validator host (deploy.yml file set)" -f docker-compose.yml -f docker-compose.behind-proxy.yml
run_config "metalgo local" -f docker-compose.metalgo.yml
run_config "metalgo prod" -f docker-compose.metalgo.yml -f docker-compose.metalgo.prod.yml
[ "$fail" -eq 0 ]
