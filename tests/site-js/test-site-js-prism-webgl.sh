#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
node --check site/assets/js/prism-webgl.js
node --check site/assets/js/prism-loader.js
node --test tests/site-js/prism-webgl.test.mjs
