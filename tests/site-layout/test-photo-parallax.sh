#!/usr/bin/env bash
# tests/site-layout/test-photo-parallax.sh — 写真は全てパララックスで動く（photo-parallax.test.mjs。public/ を読む）。
# CHAIN: none — non-broadcast. PRIME_DIRECTIVE: TESTNET-FIRST — safe.
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if node --test "$here/photo-parallax.test.mjs"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
