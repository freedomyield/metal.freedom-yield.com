#!/usr/bin/env bash
# The cron dir the render of install-notify-route.sh writes into (the installer does not make it). $1 = the row's work dir.
set -eu
mkdir -p "$1/cron.d"
