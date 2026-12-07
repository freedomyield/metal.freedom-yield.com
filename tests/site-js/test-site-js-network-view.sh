#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/peer-map.test.mjs tests/site-js/network-charts.test.mjs
# (C) no direct fetch, no hard-coded feed path, no innerHTML in the two view parts
for f in site/assets/js/peer-map.js site/assets/js/network-charts.js; do
  if grep -nE 'fetch\(|"/api/|innerHTML' "$f"; then echo "FAIL (C): $f"; exit 1; fi
done
echo "PASS (C)"
