#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
node --test tests/site-js/constants.test.mjs tests/site-js/i18n.test.mjs
